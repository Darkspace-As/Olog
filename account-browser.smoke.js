// Real DOM, synthetic content. The parser receives a fixture location and
// fixture fetch function. No visits, logins, browser profiles or external I/O.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const {chromium} = require('playwright')
const source = fs.readFileSync(path.join(__dirname, 'ios/AccountRead.js'), 'utf8')

async function run() {
  const installed = chromium.executablePath()
  const browser = await chromium.launch({
    executablePath: process.env.CHROMIUM_PATH || (fs.existsSync(installed) ? installed : '/usr/bin/chromium'),
    headless: true
  })
  try {
    const context = await browser.newContext({offline:true,serviceWorkers:'block'})
    await context.route('**/*', route => route.abort())
    const page = await context.newPage()
    const parse = async (platform, url, markup, replies = []) => {
      await page.setContent(markup)
      return page.evaluate(async ({source, platform, url, replies}) => {
        const AsyncFunction = Object.getPrototypeOf(async function(){}).constructor
        const extract = new AsyncFunction('platform','location','fetch', source)
        const fetchPage = async () => {
          const next = replies.shift()
          if (!next) throw Error('Unexpected page')
          return new Response(JSON.stringify(next.body), {status:next.status || 200})
        }
        const output = await extract(platform,new URL(url),fetchPage)
        if (replies.length) throw Error('Skipped fixture page')
        return JSON.parse(output)
      },{source,platform,url,replies})
    }

    const steam = await parse('Steam','https://steamcommunity.com/id/sample/games/',
      '<div class="gameListRow" data-appid="620"><span class="game_name">Portal 2</span>' +
      '<span class="hours_played">2 小时 5 分钟</span><a href="https://store.steampowered.com/app/620/">商店</a></div>' +
      '<div data-testid="game-card" data-appid="77"><span data-testid="game-title">Second</span></div>')
    assert.deepEqual(steam.map(x => [x.appId,x.minutes]), [['620',125],['77',undefined]])

    const indexed = await parse('Steam','https://steamcommunity.com/id/fixture/games/?tab=all',
      '<p>全部游戏 (2)</p><div data-index="0"><h3>Play only</h3><a href="steam://run/500">Play</a></div>' +
      '<div data-index="1"><h3>No link</h3><div style="background-image:url(https://shared.fastly.steamstatic.com/steam/apps/501/header.jpg)"></div></div>' +
      '<aside><div data-index="2"><h3>Ad</h3><a href="steam://run/33">Play</a></div></aside>')
    assert.deepEqual(indexed.map(x => x.appId),['500','501'])
    await page.setContent('<p>所有游戏 (3)</p><div class="gameListRow" data-appid="11"><h3>One</h3></div>')
    const feed=await page.evaluate(async raw=>{
      const AsyncFunction=Object.getPrototypeOf(async function(){}).constructor
      const read=new AsyncFunction('platform','location','fetch','foregroundSteam',raw)
      const url=new URL('https://steamcommunity.com/id/fixture/games/?tab=all')
      const xml='<gamesList><customURL>fixture</customURL><games>'+
        [11,12,13].map(id=>'<game><appID>'+id+'</appID><name>Example '+id+'</name><hoursOnRecord>2.5</hoursOnRecord></game>').join('')+
        '</games></gamesList>'
      return JSON.parse(await read('Steam',url,async ()=>new Response(xml),true))
    },source)
    assert.deepEqual(feed.map(x=>x.appId),['11','12','13'])
    assert.equal(feed[1].minutes,150)
    await page.setContent('<div id="application_config" data-userinfo=\'{"logged_in":true,"profile_url":"https://steamcommunity.com/id/fixture/"}\'></div>'+
      '<div data-accountcart=\'{"line_items":[{"packageid":1},{"bundleid":4}]}\'></div>')
    const shop=await page.evaluate(async raw=>{
      const AsyncFunction=Object.getPrototypeOf(async function(){}).constructor
      const read=new AsyncFunction('platform','location','fetch','owner','canonical','requestData',raw)
      const url=new URL('https://store.steampowered.com/cart/')
      return JSON.parse(await read('SteamStore',url,async ()=>new Response(JSON.stringify({rgOwnedApps:[11],rgWishlist:[22,33]})),'id/fixture','',true))
    },source)
    assert.deepEqual(shop,{state:'matched',owned:[11],wishes:[22,33],wishCount:2,cart:2})
    console.log('PASS: indexed Steam games, XML fallback, wishlist and cart without header counts')

    // A nested scrolling element with recycled CSS-module cards. The first
    // 197 games expose playtime. The remaining cards have titles and art only.
    const longList = await parse('Steam','https://steamcommunity.com/id/fixture/games/?tab=all',
      '<p>全部游戏 (602)</p><section style="overflow-y:auto;height:420px;width:370px">' +
      '<div style="height:18060px;position:relative"><div id="rows" style="position:absolute"></div></div></section>' +
      '<script>(' + (function() {
        const scroller=document.querySelector('section'), root=document.getElementById('rows')
        for(let i=0;i<20;i++) {
          const row=document.createElement('div')
          row.className='_x32Fixture'
          row.innerHTML='<span><img width="20" height="20"></span><b></b><span></span>'
          row.style.height='30px'
          root.append(row)
        }
        function render(){
          const offset=Math.floor(scroller.scrollTop/30)
          root.style.top=offset*30+'px'
          for(let i=0;i<root.children.length;i++) {
            const id=1+offset+i,row=root.children[i]
            row.hidden=id>602
            if(row.hidden)continue
            row.querySelector('img').setAttribute('data-src','https://shared.fastly.steamstatic.com/steam/apps/'+id+'/header.jpg')
            row.querySelector('b').textContent='Game '+id
            row.lastChild.textContent=id<=197?' 总游戏时间 5 小时':''
          }
        }
        render()
        scroller.onscroll=render
      }).toString()+')()</script>')
    assert.equal(longList.length,602)
    assert.deepEqual(longList.slice(-1).map(x=>[x.title,x.minutes]),[['Game 602',undefined]])
    assert.equal(longList.filter(x=>x.minutes===300).length,197)
    assert.deepEqual(await page.evaluate(()=>[globalThis.playlogReadState.complete,document.querySelector('section').scrollTop]),[true,0])
    console.log('PASS: Chromium nested Steam viewport, 197 timed and 405 untimed games, scroll restored')

    const epicURL = 'https://www.epicgames.com/account/transactions/purchases'
    const epic = await parse('Epic',epicURL,'',[
      {body:{orders:[{items:[{title:'First',offerId:'A'}]}],nextPageToken:'page-two'}},
      {body:{orders:[{items:[{title:'Second',catalogItemId:'B',imageUrl:'https://cdn1.epicgames.com/item.png?size=8'}]}]}}
    ])
    assert.deepEqual(epic.map(x => x.appId),['A','B'])
    assert.equal(epic[1].cover,'https://cdn1.epicgames.com/item.png')
    await assert.rejects(parse('Epic',epicURL,'',[{status:401}]),/sign-in-required/)
    await assert.rejects(parse('GOG',epicURL,''),/origin/)

    const gog = await parse('GOG','https://www.gog.com/en/account/games',
      '<article class="product-tile" data-product-id="33"><b class="product-tile__title">GOG Title</b>' +
      '<img data-src="//images.gog-statics.com/box"></article>',[{status:503}])
    // Preserve the provider URL first. ArtworkCache separately tries a .jpg
    // variant if the original fails; do not rewrite every extensionless image.
    assert.deepEqual(gog,[{title:'GOG Title',appId:'33',cover:'https://images.gog-statics.com/box'}])
    await assert.rejects(parse('GOG','https://www.gog.com/en/account/games',
      '<article class="product-tile" data-product-id="33"><b class="product-tile__title">Old cached game</b></article>',[{status:401}]),/sign-in-required/)

    const psn = await parse('PSN','https://psnprofiles.com/Player',
      '<table id="gamesTable"><tr><td><a href="https://psnprofiles.com/trophies/45-title/Player">PS Game</a></td>' +
      '<td>11/42 奖杯</td></tr></table>')
    assert.deepEqual(psn.map(x => [x.appId,x.earned,x.total]),[['45-title',11,42]])
    const xbox = await parse('Xbox','https://www.xbox.com/en-US/play/user/Player',
      '<article data-title-id="17"><h3>Game Pass</h3>0 of 12 Achievements</article>')
    assert.deepEqual(xbox.map(x => [x.appId,x.earned,x.total]),[['17',0,12]])
    const nintendo = await parse('Switch','https://accounts.nintendo.com/history',
      '<div data-software-id="ABC"><h3>Switch Game</h3>1 時間 20 分</div>' +
      '<div data-software-id="XYZ" aria-hidden="true"><h3>Not displayed</h3></div>')
    assert.deepEqual(nintendo.map(x => [x.appId,x.minutes]),[['ABC',80]])
    console.log('PASS: offline Chromium DOM fixtures for all six platforms, pagination, artwork and sign-in state')
  } finally { await browser.close() }
}
run().catch(error => {console.error(error);process.exitCode=1})

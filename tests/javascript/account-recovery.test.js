'use strict'
// Reduced, anonymous account-page examples. No requests to upstream services.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const AsyncFunction = Object.getPrototypeOf(async function(){}).constructor
const read = new AsyncFunction('platform','location','fetch','document', fs.readFileSync('ios/AccountRead.js','utf8'))
const steam = new URL('https://steamcommunity.com/id/player/games/?tab=all')
const gog = new URL('https://www.gog.com/account')
const epic = new URL('https://www.epicgames.com/account/transactions/purchases')
function link(id,title,playtime,owner=id){
 const card={getAttribute:key=>key==='data-appid'?String(owner):null,
  querySelector:key=>({textContent:key.includes('hours_played')?playtime:title})}
 return {href:'https://store.steampowered.com/app/'+id+'/',textContent:title,querySelector:()=>null,
  closest:()=>playtime==null?null:card}
}
async function checkStore(){
 const readStore=new AsyncFunction('platform','location','fetch','document','owner','canonical','requestData',fs.readFileSync('ios/AccountRead.js','utf8'))
 const page=new URL('https://store.steampowered.com/cart/')
 const data={rgOwnedApps:[11,12,13],rgWishlist:[24,25,25],nCartItemCount:0}
 const response=async (path,options)=>{
  assert.equal(path,'/dynamicstore/userdata/')
  assert.equal(options.credentials,'same-origin')
  return {ok:true,text:async()=>JSON.stringify(data)}
 }
 const link={href:'https://steamcommunity.com/id/player/'}
 const dom={querySelectorAll:q=>q.includes('#global_actions')?[link]:[],querySelector:()=>null}
 const load=(user,request=response)=>readStore('SteamStore',page,request,dom,user,'',true).then(JSON.parse)
 assert.deepEqual(await load('id/player'),{state:'matched',owned:[11,12,13],wishes:[24,25],wishCount:2,cart:0})
 assert.deepEqual(await load('id/other',assert.fail),{state:'mismatch'})
 delete data.nCartItemCount
 data.rgWishlist=[]
 assert.deepEqual(await load('id/player'),{state:'matched',owned:[11,12,13],wishes:[],wishCount:0})
 dom.querySelectorAll=q=>q.includes('#global_actions')?[link]:q.includes('[data-accountcart]')?[{getAttribute:()=>JSON.stringify({line_items:[{packageid:14},{bundleid:27}]})}]:[]
 assert.equal((await load('id/player')).cart,2)
 dom.querySelectorAll=q=>q.includes('#global_actions')?[link]:q.includes('[data-accountcart]')?[{getAttribute:()=>JSON.stringify({line_items:[{packageid:14,store_item:{name:"One"}},{bundleid:27,name:"Two"}]})}]:[]
 assert.deepEqual((await load('id/player')).cartTitles,['One','Two'])
 dom.querySelectorAll=()=>[]
 dom.querySelector=q=>q.includes('login')?{}:null
 assert.deepEqual(await load('id/player',assert.fail),{state:'login'})
 assert.equal(await readStore('SteamStore',steam,assert.fail,dom,'id/player','',true),null)
 console.log('PASS: isolated Steam storefront ownership, wishes, cart, absent vs zero, identity and login')
}
async function main(){
 await checkStore()
 const list=[link(730,'Game'),link(730,'Game','1.5 hrs'),link(99,'Wrong card','9 hrs',100),
  link(11,'Mins','42 分钟'),link(22,'Comma','1,5 hrs'),link(33,'Grouped','1,234.5 hrs'),
  link(44,'Mixed','2 小时 15 分钟'),link(55,'None','Coming soon'),link(66,'Short','< 1 hr')]
 const games=JSON.parse(await read('Steam',steam,assert.fail,{querySelectorAll:()=>list}))
 const lookup=id=>games.find(g=>g.appId===String(id))
 assert.equal(lookup(730).minutes,90)
 assert.equal(lookup(99),undefined)
 assert.equal(lookup(11).minutes,42)
 assert.equal(lookup(22).minutes,90)
 assert.equal(lookup(33).minutes,74070)
 assert.equal(lookup(44).minutes,135)
 assert.equal(lookup(55).minutes,undefined)
 assert.equal(lookup(66).minutes,undefined)
 assert.equal(games.length,7)
 const replies=values=>async()=>({ok:true,text:async()=>JSON.stringify(values.shift())})
 const game=id=>({id,title:'Sample '+id})
 const page=ids=>({products:ids.map(game),totalPages:2})
 for(const pages of [[page([1]),page([])],[page([1,2]),page([2,3])]]){
  await assert.rejects(read('GOG',gog,replies(pages)),/incomplete|overlap/)
 }
 await assert.rejects(read('GOG',gog,replies([page([1])])),/./)
 const detailed=JSON.parse(await read('GOG',gog,replies([{totalPages:1,totalProducts:2,page:1,products:[
  {...game(4),playtimeMinutes:65},{...game(5),productType:'DLC',playtime:100}]}])))
 assert.equal(detailed[0].minutes,65)
 assert.equal(detailed[1].productKind,'dlc')
 assert.equal(detailed[1].minutes,undefined)
 await assert.rejects(read('GOG',gog,replies([{...page([1]),page:2}])),/unexpected page/)
 const loaded=await read('GOG',gog,replies([page([1]),page([2])]))
 assert.equal(JSON.parse(loaded).length,2)
 const epicProducts=JSON.parse(await read('Epic',epic,replies([{orders:[{items:[
  {offerId:'1',title:'One',stats:{totalTimePlayedSeconds:9360},catalogItem:{keyImages:[{type:'OfferImageWide',url:'https://cdn.epicgames.com/game.jpg'}]}},
  {offerId:'2',title:'Two',playtime_minutes:'0'},
  {offerId:'3',title:'Three',playtime:4600,duration:3600,stats:{playtimeSeconds:-8}},
  {offerId:'4',title:'Four',playtime:'2 小时 30 分钟'}
 ]}]}])))
 assert.deepEqual(epicProducts.map(g=>g.minutes),[156,0,undefined,150])
 const extra=JSON.parse(await read('Epic',epic,replies([{orders:[{items:[
  {offerId:'a',title:'A',playTime:{unit:'seconds',value:7240}},{catalogItemId:'b',title:'B'},{catalogItemId:'c',title:'C'}]}],
  gameStats:[{catalogItemId:'b',minutesPlayed:123},{title:'C',minutesPlayed:999}]}])))
 assert.deepEqual(extra.map(g=>g.minutes),[120,123,undefined])
 const retired={innerText:'Archive',querySelector:q=>q.includes('/stats/')?{href:'https://steamcommunity.com/id/player/stats/413/'}:q.includes('game_name')?{textContent:'Archive'}:null}
 const items=JSON.parse(await read('Steam',steam,assert.fail,{querySelectorAll:q=>q.includes('.gameListRow')?[retired]:[]}))
 assert.deepEqual(items.map(item=>item.appId),['413'])
 assert.equal(epicProducts[0].cover,'https://cdn.epicgames.com/game.jpg')
 await assert.rejects(read('Epic',epic,replies([{orders:[],hasMore:true}])),/pagination/)
 await assert.rejects(read('Epic',epic,replies([{orders:[{items:[{offerId:'1',title:'Example'}]}],nextPageToken:'x'},{orders:[]}])) ,/pagination/)
 console.log('PASS: account cards, time formats, GOG page drift and interrupted Epic pages')
}
main().catch(error=>{console.error(error);process.exitCode=1})

// PSN follows only a sequential explicit next link for the same player.
;(async()=>{
 const readPage=new AsyncFunction('platform','location','fetch','document','DOMParser',fs.readFileSync('ios/AccountRead.js','utf8'))
 const url=new URL('https://psnprofiles.com/sample')
 function doc(id,next){return {
  querySelector:()=>next?{getAttribute:()=>next}:null,
  querySelectorAll:()=>[{getAttribute:()=>null,innerText:'3 of 10 Trophies',
   querySelector:q=>q.includes('a[href')?{href:'https://psnprofiles.com/trophies/'+id+'-game/sample'}:{textContent:'Fixture '+id}}]
 }}
 const two=doc(2,null),parser=class {parseFromString(){return two}}
 let calls=0
 const rows=JSON.parse(await readPage('PSN',url,async path=>{
  assert.equal(path,'/sample?page=2');calls++;return {ok:true,text:async()=>'<html>fixture</html>'}
 },doc(1,'?page=2'),parser))
 assert.deepEqual(rows.map(x=>x.appId),['1-game','2-game']);assert.equal(calls,1)
 await assert.rejects(readPage('PSN',url,assert.fail,doc(1,'https://other.invalid/sample?page=2'),parser),/pagination/)
 await assert.rejects(readPage('PSN',url,assert.fail,doc(1,'/different?page=2'),parser),/pagination/)
 console.log('Explicit PSN pagination and same-player route checks passed')
})().catch(e=>{console.error(e);process.exitCode=1})

// Small phone viewport, a long recycled list, a user who started halfway
// down, an interrupted read and a second read in the same isolated world.
;(async()=>{
 const parse=new AsyncFunction('platform','location','fetch','document','globalThis','setTimeout','Date',fs.readFileSync('ios/AccountRead.js','utf8'))
 const scope={},time={now:()=>now}
 let now=0,y=340*80
 const scroll={clientHeight:400,scrollHeight:340*400,get scrollTop(){return y},set scrollTop(x){y=Math.min(x,340*399)}}
 const doc={body:{innerText:'全部游戏：1,200'},scrollingElement:scroll,querySelectorAll:q=>{
   if(q!=='a[href]')return []
   const i=3*Math.round(y/340)
   return [1,2,3].map(n=>link(n+i,'Title '+(n+i),'5 hrs'))
 }}
 const scan=ms=>parse('Steam',steam,assert.fail,doc,scope,fn=>{now+=ms;fn()},time).then(JSON.parse)
 const partial=await scan(420)
 assert.ok(partial.length>400&&partial.length<1200)
 assert.equal(scope.playlogReadState.expected,1200)
 assert.ok(scope.playlogSteamCheckpoint)
 // 60 seconds per pass. At 300 ms per viewport this needs two continuations.
 const more=await scan(300)
 assert.ok(more.length>partial.length && more.length<1200)
 const full=await scan(300)
 assert.equal(full.length,1200)
 assert.equal(new Set(full.map(g=>g.appId)).size,1200)
 assert.equal(full.find(g=>g.appId==='1').minutes,300)
 assert.equal(scope.playlogSteamCheckpoint,undefined)
 assert.equal(y,340*80)
 await scan(500)
 doc.body.innerText='All Games (3)'
 assert.equal((await scan(100)).length,3)
 const payload={rgGames:[{nAppID:20,strName:'Test',nPlaytimeForever:75,achievements_unlocked:1,achievements_total:3}]}
 const dataPage={querySelectorAll:q=>q.startsWith('[data-profile-games]')?[{getAttribute:()=>JSON.stringify(payload)}]:[]}
 const [g]=JSON.parse(await read('Steam',steam,assert.fail,dataPage))
 assert.deepEqual([g.appId,g.minutes,g.earned,g.total],['20',75,1,3])
 let page=0
 const epicRows=await read('Epic',epic,async path=>{
  if(page)assert.ok(path.includes('nextPageToken=second'))
  const id=++page
  return {ok:true,json:async()=>({data:{orders:[{items:[{title:'Item '+id,offerId:String(id)}]}],pagination:{nextPageToken:id===1?'second':null}}})}
 })
 assert.equal(JSON.parse(epicRows).length,2)
 console.log('PASS: 1,200 Steam entries, continuation and invalidation, hydration, nested Epic paging')
})().catch(e=>{console.error(e);process.exitCode=1})

// Game lists sorted by playtime can end in hundreds of cards without stats.
// Recycle DOM nodes, like the community page. No live account or remote calls.
;(async()=>{
 const parse=new AsyncFunction('platform','location','fetch','document','globalThis','setTimeout','Date',
     fs.readFileSync('ios/AccountRead.js','utf8'))
 let now=0,y=0
 const scope={},clock={now:()=>now}
 const scroll={clientHeight:400,scrollHeight:340*61+400,get scrollTop(){return y},set scrollTop(v){y=Math.min(v,this.scrollHeight-this.clientHeight)}}
 const cards=Array.from({length:10},(_,i)=>{
   const id=()=>Math.floor(y/340)*10+i+1
   const image={get currentSrc(){return 'https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/'+id()+'/header.jpg'},alt:''}
   const card={className:'GameRow_abc',get innerText(){
     return 'Synthetic '+id()+(id()<=197?'\n总游戏时间 2 小时':id()<=300?'\n从未玩过':'')
   },get textContent(){return this.innerText},querySelectorAll:q=>q.startsWith('img')?[image]:[],querySelector:()=>null}
   image.parentElement=card
   return image
 })
 const promo={currentSrc:'https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/9999/header.jpg'}
 promo.parentElement={className:'ad',innerText:'Other game',querySelectorAll:q=>q.startsWith('img')?[promo]:[]}
 const doc={body:{innerText:'所有游戏 (602)'},scrollingElement:scroll,querySelectorAll(q){
   return q.startsWith('img')?[...cards.slice(0,Math.max(0,602-10*Math.floor(y/340))),promo]:[]
 }}
 const scan=async()=>JSON.parse(await parse('Steam',steam,assert.fail,doc,scope,(fn,ms)=>{now+=ms;fn()},clock))
 const rows=await scan()
 assert.equal(rows.length,602)
 assert.equal(scope.playlogReadState.complete,true)
 assert.equal(rows.find(x=>x.appId==='197').minutes,120)
 assert.equal(rows.find(x=>x.appId==='198').minutes,undefined)
 assert.equal(rows.find(x=>x.appId==='602').title,'Synthetic 602')
 assert.ok(!rows.some(x=>x.appId==='9999'))
 assert.equal(y,0)
 // The same-sized page header is not a reason to fabricate missing games.
 scroll.scrollHeight=340*19+400
 const partial=await scan()
 assert.equal(partial.length,200)
 assert.equal(scope.playlogReadState.complete,false)
 const start=now
 assert.equal((await scan()).length,200)
 assert.equal(scope.playlogReadState.complete,false)
 assert.ok(now-start<12000)
 console.log('PASS: 197 timed + 405 untimed Steam cards, unrelated art, bounded short read')
})().catch(e=>{console.error(e);process.exitCode=1})

// A foreground scan may checkpoint a near-complete, stable end of list.
;(async()=>{
 const scan=new AsyncFunction('platform','location','fetch','document','globalThis','setTimeout','Date','foregroundSteam',fs.readFileSync('ios/AccountRead.js','utf8'))
 for(const busy of [false,true]){
  const scope={}
  const scroll={clientHeight:400,scrollHeight:400,get scrollTop(){return 0},set scrollTop(value){}}
  const links=Array.from({length:591},(_,i)=>link(i+1,'Game '+i,'20 min'))
  const doc={body:{innerText:'所有游戏 (602)'},scrollingElement:scroll,
   querySelector:q=>q.includes('aria-busy')&&busy?{}:null,querySelectorAll:q=>q==='a[href]'?links:[]}
  let t=0
  const rows=JSON.parse(await scan('Steam',steam,assert.fail,doc,scope,(fn,ms)=>{t+=ms;fn()},{now:()=>t},true))
  assert.equal(rows.length,591)
  assert.equal(scope.playlogReadState.complete,false)
  assert.equal(scope.playlogReadState.settledSubset,!busy)
 }
 console.log('PASS: interactive partial save requires a stable, non-busy end')
})().catch(e=>{console.error(e);process.exitCode=1})

// A late gap is more than 8 seconds into the scan. A complete second sweep
// must still reach it, or positively report a stable, short end of list.
;(async()=>{
 const parse=new AsyncFunction('platform','location','fetch','document','globalThis','setTimeout','Date',
   fs.readFileSync('ios/AccountRead.js','utf8'))
 for(const [recover,slow] of [[true,false],[false,false],[true,true],[false,true]]){
  let y=0,now=0,round=0
  const scope={},clock={now:()=>now}
  const scroll={clientHeight:400,scrollHeight:340*150+400,get scrollTop(){return y},
   set scrollTop(v){y=Math.max(0,Math.min(v,this.scrollHeight-this.clientHeight))}}
  const doc={body:{innerText:'所有游戏 (602)'},scrollingElement:scroll,querySelectorAll(q){
   if(q!=='a[href]')return []
   const first=4*Math.floor(y/340)+1
   return Array.from({length:4},(_,n)=>first+n)
     .filter(n=>n<=602&&(n<558||n>=569||(recover&&round)))
     .map(n=>link(n,'Fixture '+n,'20 min'))
  }}
  const scan=async()=>JSON.parse(await parse('Steam',steam,assert.fail,doc,scope,(fn,ms)=>{now+=slow&&round?Math.max(370,ms):ms;fn()},clock))
  assert.equal((await scan()).length,591)
  assert.ok(!scope.playlogReadState.exhausted)
  round++
  if(slow){
   assert.equal((await scan()).length,591)
   assert.equal(scope.playlogReadState.advancing,true)
   assert.equal(scope.playlogReadState.exhausted,false)
  }
  assert.equal((await scan()).length,recover?602:591)
  assert.equal(scope.playlogReadState.complete,recover)
  assert.equal(!!scope.playlogReadState.exhausted,!recover)
  assert.equal(y,0)
 }
 console.log('PASS: 591/602 gap recovered late or marked partial only after rechecking to the end')
})().catch(e=>{console.error(e);process.exitCode=1})

// A first-pass total may increase during the final check. Do not report
// partial if the tail was still growing, or commit after cancellation.
;(async()=>{
 const scan=new AsyncFunction('platform','location','fetch','document','globalThis','setTimeout','Date','foregroundSteam',fs.readFileSync('ios/AccountRead.js','utf8'))
 for(const mode of ['growing','cancel','complete','background']){
  const scope={}
  let n=91,t=0
  const scroll={clientHeight:400,scrollHeight:400,get scrollTop(){return 0},set scrollTop(value){}}
  const links=Array.from({length:100},(_,i)=>link(i+1,'Game '+i,'20 min'))
  const doc={body:{innerText:'所有游戏 (100)'},scrollingElement:scroll,querySelectorAll:q=>q==='a[href]'?links.slice(0,n):[]}
  const task=scan('Steam',steam,assert.fail,doc,scope,(fn,ms)=>{
   t+=ms
   if(ms===650){
    if(mode==='cancel')scope.playlogReadState.cancelled=true
    else n=mode==='complete'?100:95
   }
   fn()
  },{now:()=>t},mode!=='background')
  if(mode==='cancel')await assert.rejects(task,/cancelled/)
  else{
   const rows=JSON.parse(await task)
   assert.equal(rows.length,mode==='complete'?100:mode==='background'?91:95)
   assert.equal(scope.playlogReadState.complete,mode==='complete')
  }
  assert.ok(!scope.playlogReadState.settledSubset)
 }
 console.log('PASS: late rows, cancellation, completed tail, and no foreground shortcut in background')
})().catch(e=>{console.error(e);process.exitCode=1})

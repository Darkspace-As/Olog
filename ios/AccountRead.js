// Executed only in an explicitly opened login sheet, on an approved account page.
// Read the separate store origin only for a requested interactive sync.
// The profile's isolated web view keeps its own session. Export neither page
// state nor credentials. A visible count of zero is distinct from no result.
if(platform==='SteamStore'){
 if(location.origin!=='https://store.steampowered.com'||!/^\/(?:cart\/?)?$/.test(location.pathname)||
    !/^(?:id\/[\w-]{1,64}|profiles\/\d{17})$/.test(owner))return null
 const viewer=()=>{
  const ids=new Set(),aliases=new Set()
  const remember=value=>{
   if(typeof value!=='string'||!value)return
   try{
    const url=new URL(value)
    if(url.origin!=='https://steamcommunity.com'||url.username||url.password)return
    const m=url.pathname.match(/^\/(id\/[\w-]{1,64}|profiles\/\d{17})\/?$/)
    if(m)(m[1].startsWith('profiles/')?ids:aliases).add(m[1])
   }catch{}
  }
  for(const a of document.querySelectorAll('#global_actions a.user_avatar, #global_actions a[href*="steamcommunity.com/profiles/"], #global_actions a[href*="steamcommunity.com/id/"], .responsive_header a.user_avatar'))remember(a.href)
  try{
   const user=JSON.parse(document.querySelector('#application_config')?.getAttribute('data-userinfo')||'{}')
   if(user.logged_in===false)return 'login'
   if(typeof user.steamid==='string'&&/^\d{17}$/.test(user.steamid))ids.add('profiles/'+user.steamid)
   remember(user.profile_url)
  }catch{}
  if(ids.size>1||aliases.size>1)return 'mismatch'
  if(!ids.size&&!aliases.size)return document.querySelector('#global_action_menu .global_action_link[href*="login"],#global_actions a[href*="/login/"]')?'login':'unknown'
  const numeric=owner.startsWith('profiles/')?owner:(typeof canonical==='string'&&/^profiles\/\d{17}$/.test(canonical)?canonical:null)
  if(numeric&&ids.size)return ids.has(numeric)?'matched':'mismatch'
  if(aliases.has(owner))return 'matched'
  return owner.startsWith('id/')&&!aliases.size?'unknown':'mismatch'
 }
 const match=viewer()
 if(match!=='matched')return JSON.stringify({state:match})
 const ids=list=>{
  if(!Array.isArray(list)||list.length>50000)return
  const output=new Set()
  for(const value of list){
   if(!/^[1-9]\d{0,9}$/.test(String(value))||Number(value)>4294967295)return
   output.add(Number(value))
  }
  return Array.from(output)
 }
 const count=value=>{
   const text=String(value??'').normalize('NFKC').trim()
   const m=text.match(/^(?:\D{0,40})(\d{1,6}|\d{1,3},\d{3})(?:\D{0,24})$/)
   if(m)return Number(m[1].replace(',',''))
 }
 const label=q=>{
  for(const el of document.querySelectorAll(q)){
   if(el.hidden||el.closest?.('[hidden],[aria-hidden="true"]'))continue
   for(const raw of [el.getAttribute('data-count'),el.getAttribute('aria-label'),el.textContent]){
    const value=count(raw)
    // A dormant cart widget often starts out with a hidden zero.
    if(value===0&&el.getClientRects&&el.getClientRects().length===0)continue
    if(value!=null)return value
   }
  }
 }
 const result={state:'matched'}
 if(typeof requestData!=='undefined'&&requestData){
  const abort=new AbortController(),timer=setTimeout(()=>abort.abort(),4500)
  try{
   const response=await fetch('/dynamicstore/userdata/',{credentials:'same-origin',mode:'same-origin',cache:'no-store',redirect:'error',signal:abort.signal})
   if(response.ok&&Number(response.headers?.get('content-length')||0)<=4194304){
    const raw=await response.text()
    if(raw.length<=4194304){
     const data=JSON.parse(raw)
     if(data.bLoggedIn===false||data.logged_in===false)return JSON.stringify({state:'login'})
     const uid=owner.startsWith('profiles/')?owner:canonical
     if(uid&&data.steamid!=null&&'profiles/'+data.steamid!==uid)return JSON.stringify({state:'mismatch'})
     const owned=ids(data.rgOwnedApps),wishes=ids(data.rgWishlist)
     if(owned?.length)result.owned=owned
     if(wishes && (wishes.length||owned?.length||data.bLoggedIn===true))result.wishes=wishes
     result.cart=count(data.nCartItemCount??data.cart_item_count)
    }
   }
  }catch{}finally{clearTimeout(timer)}
 }
 if(viewer()!=='matched')return null
 result.wishCount=result.wishes?.length??label('#wishlist_link_count,#wishlist_item_count_value,#wishlist_link,a[href*="/wishlist/"][aria-label]')
 result.cart=result.cart??label('#cart_item_count_value,#cart_item_count,#cart_link,#cart_status_data,[data-testid="cart-count"],a[href*="/cart/"][aria-label]')
 if(/^\/cart\/?$/.test(location.pathname)){
  const saveTitles=values=>{
   if(!values.length||values.length>500||values.length!==result.cart)return
   const titles=values.map(name=>typeof name==='string'?name.trim():'')
   if(titles.every(name=>name.length>0&&name.length<=300&&!/[\x00-\x1f]/.test(name)))result.cartTitles=titles
  }
  for(const node of document.querySelectorAll('[data-cart],[data-accountcart],[data-account-cart]')){
   try{
    const value=JSON.parse(node.getAttribute('data-accountcart')||node.getAttribute('data-account-cart')||node.getAttribute('data-cart'))
    const lines=(value?.cart??value)?.line_items
    if(Array.isArray(lines)&&lines.length<=5000&&lines.every(it=>it&&(it.line_item_id||it.packageid||it.bundleid))){
     result.cart=lines.length
     saveTitles(lines.map(it=>it.store_item?.name??it.package?.name??it.bundle?.name??it.name))
     break
    }
   }catch{}
  }
  const selector='[data-testid="cart-item"],.cart_item[id^="cart_row_"],[data-line-item-id],[data-featuretarget="cart-line-item"]'
  const lines=Array.from(document.querySelectorAll(selector)).filter(el=>!el.parentElement?.closest(selector)&&!el.closest?.('[hidden],[aria-hidden="true"]'))
  const busy=document.querySelector('[aria-busy="true"]')
  if(lines.length&&!busy){
   result.cart=result.cart??lines.length
   saveTitles(lines.map(line=>line.querySelector?.('[data-testid="cart-item-name"],.cart_item_desc a,.cart_item_name,a[href*="/app/"],a[href*="/sub/"],a[href*="/bundle/"]')?.textContent))
  }else if(!busy&&!lines.length&&!result.cart){
   const empty=document.querySelector('[data-testid="empty-cart"],.cart_empty')||
     Array.from(document.querySelectorAll('h1,h2,h3,[role="heading"],[role="status"]')).some(el=>
      /^(?:您的购物车为空|您的购物车是空的|购物车中没有物品|your (?:shopping )?cart is empty)[.。!！]?$/i.test(el.textContent.trim()))
   if(empty)result.cart=0
  }
 }
 return JSON.stringify(result)
}
const path=location.pathname.replace(/^\/[a-z]{2}(-[A-Za-z]{2})?\//,'/')
const steamPage=platform==='Steam' && location.hostname==='steamcommunity.com' && /^\/(profiles|id)\/[^/]+\/games\/?$/.test(location.pathname)
const consolePage=(platform==='PSN' && location.hostname==='psnprofiles.com' && /^\/[^/]+\/?$/.test(location.pathname)) ||
 (platform==='Xbox' && location.hostname==='www.xbox.com' && path.startsWith('/play/user/')) ||
 (platform==='Switch' && ['ec.nintendo.com','accounts.nintendo.com'].includes(location.hostname))
if(location.protocol!=='https:' || (location.port && location.port!=='443') || (!consolePage && !steamPage && !(path==='/account'||path.startsWith('/account/'))))throw Error('origin')
const games = new Map()
const progress=globalThis.playlogReadState={page:1,count:0}
const deadline=Date.now()+(steamPage?60000:90000)
const checkCancelled=()=>{if(progress.cancelled)throw Error('playlog-cancelled')}
const MAX_BYTES=4*1024*1024
const add = (title,id,image) => {
 if (typeof title !== 'string' || !title.trim() || title.trim().length>300 || !['string','number'].includes(typeof id) || !/^[A-Za-z0-9_.:-]{1,200}$/.test(String(id))) throw Error('item identity')
 const appId=String(id)
 let cover=''
 for(const source of Array.isArray(image)?image:[image]){
  if(typeof source!=='string'||!source||!['GOG','Epic','PSN','Xbox','Switch'].includes(platform))continue
  try{
   const url=new URL(source,location.href),host=url.hostname
   const trusted={GOG:['gog-statics.com'],Epic:['epicgames.com','unrealengine.com'],
     PSN:['psnprofiles.com','playstation.net'],Xbox:['xboxlive.com','xbox.com','microsoft.com'],
     Switch:['nintendo.com','nintendo.net','nintendo.co.jp']}[platform]
   if(url.protocol==='https:' && !url.port && !url.username && !url.password && trusted.some(domain=>host.endsWith('.'+domain))){
    url.search='';url.hash=''
    if(url.href.length<=2000){cover=url.href;break}
   }
  }catch{}
 }
 const old=games.get(appId)
 if(old&&old.title!==title.trim())throw Error('conflicting identity')
 // Epic history is newest first. Repeated purchases/claims must not erase
 // already observed product classification/link or replace a newer good image.
 if(old)games.set(appId,{...old,cover:old.cover||cover})
 else games.set(appId,{title:title.trim(),appId,cover})
 progress.count=games.size
 if(games.size>10000)throw Error('limit')
}
async function read(path,html=false){
 checkCancelled()
 const remaining=deadline-Date.now()
 if(remaining<=0)throw Error('timeout')
 const controller=new AbortController()
 const timer=setTimeout(()=>controller.abort(),Math.min(12000,remaining))
 try{
  const response=await fetch(path,{credentials:'same-origin',mode:'same-origin',redirect:'error',cache:'no-store',signal:controller.signal})
  if(response.status===401)throw Error('playlog-sign-in-required')
  checkCancelled()
  if(!response.ok)throw Error('unavailable')
  const length=response.headers?.get('content-length')
  if(length&&Number(length)>MAX_BYTES)throw Error('limit')
  // Read-only account responses; never send upstream cookies or the raw JSON to PlayLog.
  if(typeof response.text==='function'){
   const body=await response.text()
   if(body.length>MAX_BYTES||new TextEncoder().encode(body).length>MAX_BYTES)throw Error('limit')
   return html?body:JSON.parse(body)
  }
  if(html)throw Error('format')
  return await response.json()
 }finally{clearTimeout(timer)}
}
function minutes(text){
 const value=(text||'').normalize('NFKC').trim()
 if(/[<>≤≥]|不足|少于|less than/i.test(value))return
 // A decimal comma is not a thousands separator. Leave ambiguous text unset.
 const hours=value.match(/(?:^|[^\d.,-])(\d[\d.,]*)\s*(?:小时|時間|hours?|hrs?)(?![a-z])/i)
 const mins=value.match(/(?:^|[^\d.,-])(\d{1,8})\s*(?:分钟|分鐘|分|minutes?|mins?)(?![a-z])/i)
 if(!hours)return mins && +mins[1]<=100000000 ? +mins[1] : undefined
 let n=hours[1]
 if(/^\d{1,3}(,\d{3})+(\.\d+)?$/.test(n))n=n.replaceAll(',','')
 else if(/^\d{1,3}(\.\d{3})+(,\d+)?$/.test(n))n=n.replaceAll('.','').replace(',','.')
 else if(/^\d+,\d{1,2}$/.test(n))n=n.replace(',','.')
 if(!/^\d+(\.\d+)?$/.test(n)||+n>=1000000)return
 const extra=mins && mins.index>hours.index && +mins[1]<60 && Number.isInteger(+n) ? +mins[1] : 0
 return Math.round(+n*60)+extra
}
// Accept only product-level measurements with an explicit unit. Generic
// duration, order totals and account-wide stats are not a game's playtime.
function productMinutes(product){
 for(const source of [product,product.stats,product.playtime,product.playTime,product.playerStats,product.gameStats]){
  if(!source||typeof source!=='object'||Array.isArray(source))continue
  const field=(keys,max)=>{
   for(const key of keys){
    const raw=source[key]
    const n=typeof raw==='string'&&/^\d{1,10}$/.test(raw)?Number(raw):raw
    if(Number.isSafeInteger(n)&&n>=0&&n<=max)return n
   }
  }
  if(source===product.playtime||source===product.playTime){
   const value=field(['value','amount'],6000000000)
   const unit=String(source.unit||'').toLowerCase()
   if(value!=null && ['seconds','second','s'].includes(unit))return Math.floor(value/60)
   if(value!=null && ['minutes','minute','min'].includes(unit)&&value<=100000000)return value
   const explicit=field(['totalMinutes','minutes'],100000000)
   if(explicit!=null)return explicit
  }
  const mins=field(['playtimeMinutes','playtime_minutes','playTimeMinutes','totalPlaytimeMinutes','totalTimePlayedMinutes','timePlayedMinutes','minutesPlayed'],100000000)
  if(mins!=null)return mins
  const seconds=field(['playtimeSeconds','playtime_seconds','playTimeSeconds','totalPlaytimeSeconds','totalTimePlayedSeconds','timePlayedSeconds','secondsPlayed'],6000000000)
  if(seconds!=null)return Math.floor(seconds/60)
 }
 if(typeof product.playtime==='string')return minutes(product.playtime)
}
if(consolePage){
 // Only visible game rows. Never collect order numbers, email or payment details.
 const selector=platform==='PSN' ? '#gamesTable tr, .game-row' : platform==='Xbox' ?
    '[data-testid="game-achievements"], a[href*="/achievements/"], [data-title-id]' :
    '[data-nsa-id], [data-software-id], .purchase-history-item, .transaction-item'
 function collectConsole(doc){
 for(const card of doc.querySelectorAll(selector)){
  if(card.hidden||card.getAttribute('aria-hidden')==='true')continue
  const anchor=card.querySelector('a[href*="/trophies/"], a[href*="/products/"], a[href*="/store/"]')
  const title=(card.querySelector('.title, .game-title, .product-name, [data-testid="game-title"], h3')?.textContent||anchor?.textContent||card.querySelector('img')?.alt||'').trim()
  const id=card.getAttribute('data-title-id')||card.getAttribute('data-nsa-id')||card.getAttribute('data-software-id')||
    anchor?.href?.match(/\/(?:trophies|products|store)\/([A-Za-z0-9_-]+)/)?.[1]||card.href?.match(/\/achievements\/(\d+)/)?.[1]
  if(!id||!title||title.length>300||!/^[A-Za-z0-9_.:-]{1,200}$/.test(id))continue
  const art=card.querySelector('img')
  add(title,id,[art?.currentSrc,art?.getAttribute?.('data-src'),art?.src])
  const text=card.innerText||card.textContent||''
  const count=text.match(/(\d{1,5})\s*(?:\/|of)\s*(\d{1,5})\s*(?:trophies|achievements|奖杯|成就)/i)
  if(platform!=='Switch' && count && +count[1]<=+count[2])Object.assign(games.get(id),{earned:+count[1],total:+count[2]})
  const entry=games.get(id)
  // Only a per-title list price denominated in CNY. Never use order totals,
  // membership prices or an unqualified currency symbol as account value.
  const quote=card.querySelector?.('[data-list-price-cents][data-currency="CNY"]')
  const cents=quote?.getAttribute?.('data-list-price-cents')
  if(typeof cents==='string' && /^(0|[1-9][0-9]{0,8})$/.test(cents) && +cents<=100000000)entry.listCNY=+cents
  if(platform==='Xbox'){
   const score=text.match(/(\d{1,7})\s*\/\s*(\d{1,7})\s*(?:G\b|Gamerscore|成就点)/i)
   if(score && +score[1]<=+score[2])Object.assign(entry,{points:+score[1],maxPoints:+score[2]})
  }
  if(platform==='PSN'){
   const tiers=['platinum','gold','silver','bronze'].map(t=>card.querySelector?.('.trophy-count.'+t+', .trophy.'+t+', .'+t+' .count')?.textContent?.trim())
   if(tiers.every(t=>/^\d{1,5}$/.test(t||''))){
    const sum=tiers.reduce((a,t)=>a+Number(t),0)
    if(sum<=100000 && (entry.earned==null||entry.earned===sum)){entry.trophyTiers=tiers.map(Number);entry.earned=sum}
   }
  }
  const timeText=card.querySelector?.('.playtime, .play-time, [data-testid="playtime"]')?.textContent
  const reported=minutes(timeText)??(platform==='Switch'?minutes(text):undefined)
  if(reported!=null)games.get(id).minutes=reported
 }
 }
 collectConsole(document)
 // Public PSNProfiles can expose explicit next links. Follow only sequential
 // pages of this exact player, never a new origin or a different account.
 if(platform==='PSN'&&typeof DOMParser==='function'&&typeof document.querySelector==='function'){
  let doc=document,previous=Number(new URL(location.href).searchParams.get('page')||'1')
  const origin='https://psnprofiles.com',owner=location.pathname.replace(/\/$/,'')
  for(let step=1;step<100;step++){
   const link=doc.querySelector('a[rel="next"], a.next, .pagination a[aria-label="Next"]')
   if(!link)break
   const raw=link.getAttribute('href')
   if(!raw)throw Error('pagination')
   const next=new URL(raw,origin+owner+'?page='+previous)
   const page=Number(next.searchParams.get('page'))
   if(next.origin!==origin||next.username||next.password||next.pathname.replace(/\/$/,'')!==owner||
     !Number.isInteger(page)||page!==previous+1||page>100||[...next.searchParams.keys()].some(x=>x!=='page'))throw Error('pagination')
   const count=games.size
   doc=new DOMParser().parseFromString(await read(next.pathname+next.search,true),'text/html')
   collectConsole(doc)
   if(games.size===count)throw Error('incomplete page')
   progress.page=page;previous=page
   if(step===99&&doc.querySelector('a[rel="next"], a.next, .pagination a[aria-label="Next"]'))throw Error('limit')
  }
 }
}else if(steamPage){
 // Read only game cards rendered on the library page. No cookies or login fields.
 const cards=new Map()
 const appID=link=>{
  try {
   const url=new URL(link.href,location.href)
   if(!['https://store.steampowered.com','https://steamcommunity.com'].includes(url.origin))return
   return url.pathname.match(/^\/app\/([1-9]\d{0,9})(?:\/|$)/)?.[1]
  }catch{}
 }
 // Some rows for retired titles have no store link or capsule. Only use
 // numeric game IDs from a stats link in an identified library row.
 const statsID=card=>{
  const href=card?.querySelector?.('a[href*="/stats/"]')?.href
  if(!href)return
  try{
   const u=new URL(href,location.href)
   if(u.origin!==location.origin)return
   const prefix=location.pathname.replace(/games\/?$/,'stats/')
   if(u.pathname.startsWith(prefix))return u.pathname.slice(prefix.length).match(/^([1-9]\d{0,9})(?:\/|$)/)?.[1]
  }catch{}
 }
 const rowSelector='.gameListRow, .gameListRowItem, [data-appid], [data-game-appid], [data-app-id], .gameListRow[id^="game_"], [data-testid="game-row"], [class*="gamelistitem" i], [class*="gameslistitem" i], [class*="gamelistrow" i], [data-testid="game-card"]'
 const rowOwner=card=>card?.getAttribute?.('data-appid')||card?.getAttribute?.('data-game-appid')||card?.getAttribute?.('data-app-id')||card?.id?.match(/^game_([1-9]\d{0,9})$/)?.[1]
 const imageSelector='img[src*="/apps/"], img[data-src*="/apps/"], img[data-original*="/apps/"], img[srcset*="/apps/"], img[data-srcset*="/apps/"]'
 const titleSelector='.gameListRowItemName, .game_name, [data-testid="game-title"], [class*="gamename" i], [class*="gametitle" i]'
 const timeSelector='.hours_played, .gameListRowItemHours, [data-testid="playtime"], [class*="playtime" i]'
 const hidden=card=>card?.hidden||card?.getAttribute?.('aria-hidden')==='true'
 let scrollSample
 function imageID(image){
  if(!image)return
  // A recycled image can still display the last downloaded currentSrc.
  // Prefer the current row's lazy source and declared src during the swap.
  for(const source of [image.getAttribute?.('data-src'),image.getAttribute?.('data-original'),image.getAttribute?.('src'),image.src,image.currentSrc,...((image.getAttribute?.('srcset')||'')+','+(image.getAttribute?.('data-srcset')||'')).split(',').map(value=>value.trim().split(/\s+/)[0])]){
   if(!source)continue
   try{
    const url=new URL(source,location.href)
    if(url.protocol==='https:'&&!url.port&&!url.username&&!url.password&&
      (url.hostname.endsWith('.steamstatic.com')||url.hostname.endsWith('.steamusercontent.com')||url.hostname==='steamcdn-a.akamaihd.net')){
     const id=url.pathname.match(/\/apps\/([1-9]\d{0,9})\//)?.[1]
     if(id)return id
    }
   }catch{}
  }
 }
 const totalLabel=/(?:总计游戏时间|总计已玩|总游戏时数|總遊戲時數|总游玩时间|总游戏时间|总时长|總遊玩時間|總遊戲時間|累计游玩时间|累計遊玩時間|遊玩總時間|total playtime|total time played|hours played|playtime total)\s*[:：]?\s*([^\n]+)/i
 const scoreLabel=/(?:成就|achievements?)\s*[:：]?\s*(\d{1,5})\s*\/\s*(\d{1,5})/i
 function plausibleTitle(value){
  const title=(value||'').trim()
  return title&&title.length<=300&&!/^(?:store page|商店页面|商店|visit store page|成就|achievements|game logo|game cover|capsule|header|library|cover|image)$/i.test(title)&&!totalLabel.test(title)&&!scoreLabel.test(title)?title:''
 }
 // The tail of a playtime-sorted library may have neither time nor badges.
 // Learn the layout only from positively identified cards in this document.
 // An isolated store image, promotion or multi-app ancestor is not a game.
 const rowLayouts=new Set()
 const unplayed=/(?:^|\n)\s*(?:从未玩过|从未游玩|从未运行过|尚未游玩|尚未玩过|未曾游玩|從未遊玩|從未玩過|never played|not yet played|no playtime(?: on record)?)\s*(?:\n|$)/i
 function rowTitle(body){
  for(const line of body.split(/\n/)){
   const name=line.replace(totalLabel,'').replace(scoreLabel,'').trim()
   if(!unplayed.test(name)&&plausibleTitle(name))return name
  }
 }
 function inferredRow(image,id,sharedAncestors){
  let card=image.parentElement
  for(let depth=0;card&&depth<6;depth++,card=card.parentElement){
   if(hidden(card)||sharedAncestors.has(card)||card===document.body||card===document.documentElement)break
   const ids=new Set([...(card.querySelectorAll?.(imageSelector)||[])].map(imageID).filter(Boolean))
   const links=[...(card.querySelectorAll?.('a[href]')||[])].map(appID).filter(Boolean)
   for(const linked of links)ids.add(linked)
   if(ids.size>1){sharedAncestors.add(card);break}
   const owner=rowOwner(card)
   if((owner&&owner!==id)||ids.size!==1||!ids.has(id))break
   const body=card.innerText||card.textContent||''
   if(body.length>1200)break
   const layout=typeof card.className==='string'&&card.className.trim() ? depth+'|'+card.className.trim():null
   if(totalLabel.test(body)||scoreLabel.test(body)||/(?:hrs?|hours?)\s+on record/i.test(body)||unplayed.test(body)){
    if(layout&&rowLayouts.size<64)rowLayouts.add(layout)
    return card
   }
   if(progress.expected&&layout&&rowLayouts.has(layout)&&rowTitle(body))return card
   if(progress.expected&&rowTitle(body)&&card.querySelector?.('a[href="steam://run/'+id+'"],a[href="steam://rungameid/'+id+'"]')?.href)return card
  }
 }
 function capture(id,card,link,image,inferred=false){
  if(!id||!/^[1-9]\d{0,9}$/.test(id)||Number(id)>4294967295||hidden(card))return
  const owner=rowOwner(card)
  if(owner&&owner!==id)return
  const body=card?.innerText||card?.textContent||''
  const title=[card?.querySelector?.(titleSelector)?.textContent,card?.querySelector?.('h2,h3,h4')?.textContent,
    image?.alt,link?.querySelector?.('img')?.alt,link?.textContent,link?.title,
    (inferred||owner===id||card?.matches?.(rowSelector))?rowTitle(body):undefined].map(plausibleTitle).find(Boolean)||''
  let fallback=''
  try{fallback=decodeURIComponent(new URL(link.href).pathname.split('/')[3]||'').replaceAll('_',' ')}catch{}
  const name=title||plausibleTitle(fallback)||plausibleTitle(card?.getAttribute?.('data-game-name'))
  if(!name||name.length>300)return
  const totalTime=body.match(totalLabel)
  const duration=minutes(totalTime?.[1])??minutes(card?.querySelector?.(timeSelector)?.textContent)??minutes(body.match(/([\d.,]+\s*(?:hrs?|hours?))\s+on record/i)?.[1])
  const score=body.match(scoreLabel)
  const earned=score&&+score[1]<=+score[2]?+score[1]:undefined
  const total=earned!=null?+score[2]:undefined
  const prior=cards.get(id)
  const recentText=body.match(/([\d.,]+\s*(?:hrs?|hours?|小时))\s*(?:last 2 weeks|past 2 weeks|过去两周)/i)
  const recent=minutes(recentText?.[1])
  const fortnight=(recent!=null&&recent<=20160)?recent:prior?.fortnight
  const quality=(card?4:0)+(duration!=null?2:0)+(name===fallback?0:1)
  if(!prior||prior.quality<quality)cards.set(id,{name,fortnight,duration:duration??prior?.duration,earned:earned??prior?.earned,total:total??prior?.total,quality})
  else{
   if(prior.duration==null&&duration!=null)prior.duration=duration
   if(prior.fortnight==null&&fortnight!=null)prior.fortnight=fortnight
   if(prior.earned==null&&earned!=null){prior.earned=earned;prior.total=total}
  }
  if(cards.size>10000)throw Error('limit')
 }
 // Older community library pages include an explicit rgGames JSON array.
 // Read only inline, bounded JSON; never evaluate page script or export it.
 function acceptRows(rows){
    if(!Array.isArray(rows)||!rows.length||rows.length>10000)return false
    const validated=new Map()
    for(const row of rows){
     const id=String(row?.appid??row?.nAppID??row?.appID??'')
     const name=typeof (row?.name??row?.strName)==='string'?plausibleTitle(row.name??row.strName):''
     if(!/^[1-9]\d{0,9}$/.test(id)||Number(id)>4294967295||!name||validated.has(id)){validated.clear();break}
     // playtime_forever is explicitly minutes; formatted hours require units.
     const raw=row.playtime_forever??row.nPlaytimeForever
     const duration=Number.isSafeInteger(raw)&&raw>=0&&raw<=100000000?raw:minutes(typeof row.hours_forever==='string'&&/^[0-9]+(?:\.[0-9]+)?$/.test(row.hours_forever)?row.hours_forever+' hrs':'')
     const earned=row.achievements_unlocked,total=row.achievements_total
     const hasScore=Number.isInteger(earned)&&Number.isInteger(total)&&earned>=0&&earned<=total&&total<=100000
     const recent=row.playtime_2weeks
     validated.set(id,{name,duration,quality:2,...(Number.isSafeInteger(recent)&&recent>=0&&recent<=20160?{fortnight:recent}:{}),...(hasScore?{earned,total}:{})})
    }
    if(validated.size===rows.length){
     for(const [id,row] of validated)if(!cards.has(id))cards.set(id,row)
     progress.structured=validated.size
     return true
    }
 }
 function structured(){
  // The community page may hydrate from a serialized game list. Accept
  // only explicitly named game fields, never any generic app recommendations.
  for(const node of Array.from(document.querySelectorAll('[data-profile-games], [data-profile-gameslist], [data-profile-games-list], #games_list_root[data-games], #gameslist[data-games]')).slice(0,4)){
   const json=node.getAttribute?.('data-profile-games')||node.getAttribute?.('data-profile-gameslist')||node.getAttribute?.('data-profile-games-list')||node.getAttribute?.('data-games')
   if(typeof json!=='string'||json.length>MAX_BYTES)continue
   let data
   try{data=JSON.parse(json)}catch{continue}
   if(acceptRows(Array.isArray(data)?data:data?.rgGames??data?.games??data?.rgOwnedGames??data?.response?.games))return
  }
  for(const node of Array.from(document.querySelectorAll('script:not([src])')).slice(0,128)){
   const script=node.textContent
   if(typeof script!=='string'||script.length>MAX_BYTES)continue
   const marker=/(?:\b(?:g_)?rgGames\s*=|"rgGames"\s*:)\s*(\[)/g
   let tries=0
   for(const match of script.matchAll(marker)){
    if(++tries>8)break
    const start=match.index+match[0].length-1
    let depth=0,quoted=false,escaped=false,end=-1
    for(let i=start;i<script.length;i++){
     const char=script[i]
     if(quoted){if(escaped)escaped=false;else if(char==='\\')escaped=true;else if(char==='"')quoted=false;continue}
     if(char==='"')quoted=true
     else if(char==='[')depth++
     else if(char===']'&&--depth===0){end=i+1;break}
    }
    if(end<0)continue
    let rows
    try{rows=JSON.parse(script.slice(start,end))}catch{continue}
    if(acceptRows(rows))return
   }
  }
 }
 // Do not repeatedly force layout on hundreds of unchanged rows. A virtual
 // list may reuse its nodes. Invalidate when identity, text or artwork changes.
 // Track virtual row indices separately from IDs. A recycled viewport can
 // add games and still skip a few rows; "no new IDs" alone misses these gaps.
 const indexOffsets=new Map()
 function observeIndex(card,id){
  if(typeof foregroundSteam==='undefined'||!foregroundSteam||!id||!cards.has(id))return
  const container=card?.closest?.('[aria-rowindex],[aria-posinset],[data-index]')
  const raw=container?.getAttribute?.('aria-rowindex')??container?.getAttribute?.('aria-posinset')??container?.getAttribute?.('data-index')
  if(!/^\d{1,5}$/.test(raw)||Number(raw)>10000||!container.getBoundingClientRect)return
  const y=container.getBoundingClientRect().top
  const offset=scrollHost?.scrollTop??0
  if(Number.isFinite(y))indexOffsets.set(Number(raw),offset+y-(scrollHost?.getBoundingClientRect?.().top||0))
 }
 let scrollHost
 const visited=new WeakMap()
 function unchanged(node,marker){
  if(!node||!node.textContent)return false
  const stamp=marker+'|'+node.textContent+'|'+(node.querySelector?.(imageSelector)?.alt||'')
  if(visited.get(node)===stamp)return true
  visited.set(node,stamp)
  return false
 }
 function collect(){
  checkCancelled()
  for(const link of document.querySelectorAll('a[href]')){
   const id=appID(link)
   if(!id)continue
   const card=link.closest?.(rowSelector)
   // Community app links identify a game only inside a library row.
   if(!card && !link.href.startsWith('https://store.steampowered.com/'))continue
   if(!card && link.closest?.('aside,nav,footer,[role="complementary"],[data-testid="recommendations"]'))continue
   if(card&&unchanged(card,'card:'+id))continue
   capture(id,card,link,card?.querySelector?.(imageSelector))
  }
  for(const card of document.querySelectorAll(rowSelector)){
   if(hidden(card))continue
   const link=card.querySelector?.('a[href*="/app/"]')
   const image=card.querySelector?.(imageSelector)
   const run=card.querySelector?.('a[href^="steam://run/"],a[href^="steam://rungameid/"]')
   const runID=run?.href?.match(/^steam:\/\/(?:run|rungameid)\/([1-9]\d{0,9})\/?$/)?.[1]
   const id=rowOwner(card)||appID(link||{})||runID||statsID(card)||imageID(image)
   if(!unchanged(card,'card:'+id))capture(id,card,link,image)
   if(id&&cards.has(id)){scrollSample=card;observeIndex(card,id)}
  }
  // A recycled list may have hundreds of image-only rows. Check a shared
  // multi-game ancestor just once per frame, never across different frames.
  const sharedAncestors=new WeakSet()
  for(const image of document.querySelectorAll(imageSelector)){
   const id=imageID(image)
   if(!id)continue
   if(!scrollSample)scrollSample=image
   const known=image.closest?.(rowSelector)
   const card=known||inferredRow(image,id,sharedAncestors)
   if(!card)continue
   observeIndex(card,id)
   if(unchanged(card,'card:'+id))continue
   const link=[...(card.querySelectorAll?.('a[href]')||[])].find(link=>appID(link)===id)
   capture(id,card,link,image,!known)
   if(cards.has(id)){scrollSample=card;observeIndex(card,id)}
  }
  // Virtual rows can be rendered entirely as a background or a play
  // button. Require a single game, a title and an indexed library row.
  if(progress.expected && cards.size<progress.expected){
   for(const row of document.querySelectorAll('[aria-rowindex],[aria-posinset],[data-index]')){
    if(hidden(row)||row.closest?.('aside,nav,footer,[role="complementary"],[data-testid="recommendations"]'))continue
    const ids=new Set()
    for(const child of row.querySelectorAll?.('a[href],img,[style*="/apps/"]')||[]){
     const id=appID(child)||imageID(child)||child.href?.match(/^steam:\/\/(?:run|rungameid)\/([1-9]\d{0,9})\/?$/)?.[1]
     if(id)ids.add(id)
     const bg=child.style?.backgroundImage?.match(/url\(["']?([^"')]+)/)?.[1]
     const bgID=bg&&imageID({src:bg})
     if(bgID)ids.add(bgID)
    }
    const stat=statsID(row)
    if(stat)ids.add(stat)
    if(ids.size!==1)continue
    const [id]=ids
    const label=row.querySelector?.(titleSelector+',h2,h3,h4')
    if(!plausibleTitle(label?.textContent))continue
    if(!cards.has(id))capture(id,row,null,row.querySelector?.(imageSelector),true)
    if(cards.has(id)){scrollSample=row;observeIndex(row,id)}
   }
  }
  progress.count=cards.size
  let scored=0,earned=0
  for(const row of cards.values())if(row.earned!=null){scored++;earned+=row.earned}
  progress.scored=scored;progress.earned=earned
 }
 structured()
 // Modern Steam pages virtualize the game list. Collect each visible page,
 // including recycled rows. Stop on observed total, timeout, or no progress.
 const expectedText=document.body?.innerText||''
 const declared=expectedText.normalize('NFKC').match(/(?:所有游戏|全部游戏|所有遊戲|全部遊戲|All Games)\s*(?:[:(]\s*)?(\d[\d,]*)/i)
 const expected=declared?Number(declared[1].replaceAll(',','')):null
 if(Number.isInteger(expected)&&expected>10000)throw Error('limit')
 if(Number.isInteger(expected)&&expected>=0)progress.expected=expected
 else if(progress.structured)progress.expected=progress.structured
 collect()
 let scroll=document.scrollingElement
 // Some mobile layouts scroll inside the games panel, not the document.
 const sample=scrollSample||document.querySelector?.(rowSelector)
 if(typeof getComputedStyle==='function'){
  for(let parent=sample?.parentElement;parent;parent=parent.parentElement){
   if(parent.scrollHeight>parent.clientHeight+8 && /auto|scroll/.test(getComputedStyle(parent).overflowY)){
    scroll=parent;break
   }
  }
 }
 // This checkpoint lives only in the isolated world of this document.
 // Never carry game rows across navigation, players, filters or changed totals.
 const key=location.href||location.pathname
 const prior=globalThis.playlogSteamCheckpoint
 delete globalThis.playlogSteamCheckpoint
 const resume=prior&&prior.key===key&&prior.document===document&&prior.expected===progress.expected&&
    Date.now()-prior.time<300000&&prior.scroll===scroll&&cards.size<=prior.rows.size&&
    Array.from(cards.keys()).some(id=>prior.rows.has(id))
 if(resume)for(const layout of prior.layouts||[])rowLayouts.add(layout)
 if(resume)for(const [id,row] of prior.rows){
  const newer=cards.get(id)
  if(!newer)cards.set(id,row)
  else for(const k of ['duration','earned','total','fortnight'])if(newer[k]==null)newer[k]=row[k]
 }
 progress.count=cards.size
 scrollHost=scroll
 const incomplete=()=>progress.expected==null||cards.size<progress.expected
 if(scroll&&incomplete()&&(progress.expected||scroll.scrollHeight>scroll.clientHeight+8)){
  const original=scroll.scrollTop
  let stalled=0,noNew=0,position=0
  // A second traversal covers the gaps, including those more than eight
  // seconds from the top. Advance over known IDs with an overlapping stride.
  const restart=!!(resume&&prior.atBottom)
  const sweep=restart||!!(resume&&prior.sweeping)
  const checkpointSize=sweep&&!restart?prior.checkpointSize:cards.size
  let lastGrowth=Date.now()
  const gaps=[]
  const foreground=typeof foregroundSteam==='boolean' && foregroundSteam
  progress.rechecking=!!resume
  const wait=async ms=>{await new Promise(resolve=>setTimeout(resolve,ms));collect()}
  try{
   // Start at the top even if this tab was previously scrolled. Revisit
   // the last screen on continuation to cover slow, recycled React rows.
   const start=resume&&!restart?Math.max(0,prior.position-scroll.clientHeight):0
   if(original!==start){scroll.scrollTop=start;await wait(160)}
   for(let page=2;page<=1800&&Date.now()+850<deadline&&incomplete();page++){
    const before=cards.size,top=scroll.scrollTop,height=scroll.scrollHeight
    scroll.scrollTop=Math.min(height,top+Math.max(1,Math.floor(scroll.clientHeight*(sweep?0.61:0.85))))
    await wait(top===scroll.scrollTop?350:(sweep?120:85))
    progress.page=page
    if(!progress.structured&&stalled===2)structured()
    // Re-reading previously collected rows should not incur a network wait
    // for every viewport. Allow a short grace period for lazy rendering.
    if(cards.size===before&&cards.size>0&&top!==scroll.scrollTop&&incomplete()&&(!resume||noNew<2))await wait(205)
    if(foreground&&cards.size===before&&scroll.scrollTop!==top&&gaps.length<12)gaps.push(top)
    if(cards.size!==before)lastGrowth=Date.now()
    progress.rechecking=cards.size===before&&cards.size>0&&Date.now()-lastGrowth>=1800
    position=scroll.scrollTop
    stalled=cards.size===before&&top===position&&height===scroll.scrollHeight?stalled+1:0
    noNew=cards.size===before?noNew+1:0
    if(stalled>=7||(!resume && Date.now()-lastGrowth>=8000))break
    if(!resume&&noNew>=(cards.size===0?4:20))break
   }
   checkCancelled()
   progress.bottom=stalled>=7&&position+scroll.clientHeight>=scroll.scrollHeight-8
   // For a near-complete interactive read, revisit skipped frames and the
   // final viewport now instead of scanning hundreds of rows all over again.
   if(foreground&&progress.bottom&&scroll.clientHeight>0&&progress.expected>cards.size&&
      cards.size>=progress.expected*0.90&&Date.now()+1800<deadline){
    const end=scroll.scrollHeight
    const targeted=[]
    const indexes=[...indexOffsets.keys()].sort((a,b)=>a-b)
    for(let k=1;k<indexes.length&&targeted.length<16;k++){
     const a=indexes[k-1],b=indexes[k]
     if(b-a<=1||b-a>32)continue
     const mid=(indexOffsets.get(a)+indexOffsets.get(b))/2
     if(mid>0&&mid<end)targeted.push(Math.max(0,mid-scroll.clientHeight*0.93))
    }
    for(const gap of [...targeted,...gaps,Math.max(0,position-scroll.clientHeight)]){
     if(!incomplete()||Date.now()+1550>=deadline)break
     scroll.scrollTop=gap+Math.floor(scroll.clientHeight*0.43)
     await wait(220)
    }
    scroll.scrollTop=position
    await wait(400)
    const seen=cards.size
    await wait(650)
    structured()
    checkCancelled()
    progress.bottom=scroll.scrollHeight===end&&scroll.scrollTop+scroll.clientHeight>=end-8
    progress.settledSubset=progress.bottom&&seen===cards.size&&cards.size<progress.expected&&
      (location.href||location.pathname)===key&&!document.querySelector?.('[aria-busy="true"], .profile_private_info')
   }
   if(cards.size&&incomplete()&&(progress.expected||!progress.bottom)){
    progress.more=true
    progress.advancing=!progress.bottom&&position>(restart||!resume?0:prior.position)
    progress.exhausted=!!(sweep && progress.bottom && cards.size===checkpointSize &&
      progress.expected>cards.size && scroll.clientHeight>0 && document===prior.document)
    // A short count at the bottom is a reason to rescan gaps from the top.
    globalThis.playlogSteamCheckpoint={document,scroll,key,position,atBottom:progress.bottom,sweeping:sweep,checkpointSize,
      time:Date.now(),expected:progress.expected,rows:cards,layouts:rowLayouts}
   }
  }finally{scroll.scrollTop=original}
 }
 checkCancelled()
 // On a short read, use the same community profile's full games feed
 // when available. A sign-in page, generic XML or a different owner is ignored.
 if(progress.bottom&&progress.expected>cards.size&&typeof DOMParser==='function'&&
    typeof foregroundSteam!=='undefined'&&foregroundSteam&&Date.now()+5000<deadline){
  progress.rechecking=true
  const abort=new AbortController(),timer=setTimeout(()=>abort.abort(),4100)
  try{
   const owner=location.pathname.replace(/\/games\/?$/,'').slice(1)
   const response=await fetch('/'+owner+'/games/?tab=all&xml=1',{mode:'same-origin',credentials:'same-origin',
       redirect:'error',cache:'no-store',signal:abort.signal})
   if(response.ok && Number(response.headers.get('content-length')||0)<=MAX_BYTES){
    const body=await response.text()
    if(body.length<=MAX_BYTES&&/^\s*(?:<\?xml[^>]*>\s*)?<gamesList[\s>]/.test(body)&&!body.includes('<!DOCTYPE')){
     const doc=new DOMParser().parseFromString(body,'application/xml')
     const value=(n,t)=>n.querySelector(t)?.textContent?.trim()
     const id=value(doc,'gamesList > steamID64'),alias=value(doc,'gamesList > customURL')
     if(!doc.querySelector('parsererror')&&((/^\d{17}$/.test(id)&&owner==='profiles/'+id)||(alias&&owner==='id/'+alias))){
      const rows=Array.from(doc.querySelectorAll('gamesList > games > game'),n=>({
       appid:value(n,'appID'),name:value(n,'name'),hours_forever:value(n,'hoursOnRecord')?.replaceAll(',','')
      }))
      const ids=new Set(rows.map(r=>r.appid))
      if(ids.size===rows.length&&rows.length===progress.expected&&[...cards.keys()].every(key=>ids.has(key)))acceptRows(rows)
     }
    }
   }
  }catch{}finally{clearTimeout(timer)}
  checkCancelled()
  if(cards.size===progress.expected){progress.more=false;delete globalThis.playlogSteamCheckpoint}
 }
 progress.rechecking=false
 if(cards.size===0)throw Error('playlog-no-readable-rows')
 progress.complete=progress.expected!=null?cards.size===progress.expected:
     !progress.more&&(progress.bottom===true||progress.structured===cards.size)
 progress.scored=0;progress.earned=0
 for(const [id,card] of cards){
  add(card.name,id)
  if(card.earned!=null){progress.scored++;progress.earned+=card.earned}
  Object.assign(games.get(id),{minutes:card.duration,earned:card.earned,total:card.total,fortnight:card.fortnight})
  games.get(id).cover='https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/'+id+'/library_600x900.jpg'
 }
}else if(platform==='GOG' && ['www.gog.com','gog.com'].includes(location.hostname) && /^\/account(?:\/games)?\/?$/.test(path)){
 let total=null
 const seenPages=new Set()
 for(let page=1;page<=200;page++){
  progress.page=page
  let data
  try {data=await read('/account/getFilteredProducts?mediaType=1&page='+page)}
  catch(error){
   // Preview visible library cards only when the first library request is unavailable.
   if(error.message==='playlog-sign-in-required'||page!==1 || typeof document==='undefined'||!/^\/account(?:\/games)?\/?$/.test(path))throw error
   for(const card of document.querySelectorAll('.product-tile[data-product-id], .product-row[data-product-id]')){
    const id=card.getAttribute('data-product-id')
    const title=card.querySelector('.product-tile__title, .product-row__title')?.textContent?.trim()
    const art=card.querySelector('img')
    if(title && /^\d+$/.test(id)){
     add(title,id,[art?.currentSrc,art?.getAttribute?.('data-src'),art?.src])
     const shown=minutes(card.querySelector('.playtime, .play-time, [data-testid="playtime"]')?.textContent)
     if(shown!=null)games.get(id).minutes=shown
    }
   }
   if(!games.size)throw error
   break
  }
  if(page===1 && Number(data.totalPages)===0 && data.products?.length===0)break
  const pages=Number(data.totalPages)
  if(!Array.isArray(data.products)||!Number.isInteger(pages)||pages<1||pages>200||(total!==null&&total!==pages))throw Error('format')
  if(data.page!=null&&Number(data.page)!==page)throw Error('unexpected page')
  const count=Number(data.totalProducts)
  if(Number.isSafeInteger(count)&&count>0&&count<=10000)progress.expected=count
  total=pages
  if(total>1&&!data.products.length)throw Error('incomplete page')
  const signature=JSON.stringify(data.products.map(g=>String(g.id)).sort())
  if(seenPages.has(signature))throw Error('repeated page')
  seenPages.add(signature)
  for(const game of data.products){
   if(games.has(String(game.id)))throw Error('overlapping pages')
   add(game.title,game.id,[game.images?.horizontal,game.images?.boxArt,game.image,game.images?.logo,game.images?.background])
   const entry=games.get(String(game.id))
   if(game.currencyCode==='CNY' && Number.isSafeInteger(game.listPriceInCents) && game.listPriceInCents>=0 && game.listPriceInCents<=100000000)entry.listCNY=game.listPriceInCents
   const duration=productMinutes(game)
   if(Number.isSafeInteger(duration)&&duration>=0&&duration<=100000000)entry.minutes=duration
   const kind=typeof game.productType==='string'?game.productType.toLowerCase():''
   if(['dlc','addon','expansion'].includes(kind))entry.productKind='dlc'
   if(['soundtrack','extra','other'].includes(kind))entry.productKind='other'
  }
  if(page>=total)break
  if(page===200)throw Error('limit')
 }
}else if(platform==='Epic' && ['accounts.epicgames.com','www.epicgames.com'].includes(location.hostname)){
 let token=''
 const seen=new Set()
 for(let page=0;page<200;page++){
  progress.page=page+1
  const query=new URLSearchParams({pageSize:'40',sortBy:'DATE',sortDir:'DESC',nextPageToken:token})
  const envelope=await read('/account/v2/payment/ajaxGetOrderHistory?'+query)
  const data=Array.isArray(envelope?.orders)?envelope:envelope?.data
  if(!data)throw Error('format')
  if(!Array.isArray(data.orders))throw Error('format')
  for(const order of data.orders){
   if(!order||typeof order!=='object')throw Error('format')
   if(/cancel|refund|fail|pending|chargeback|revers/i.test(String(order.orderStatus||order.status)))continue
   if(!Array.isArray(order.items))throw Error('format')
   for(const item of order.items){
    const images=[item.keyImages,item.images,item.catalogItem?.keyImages].filter(Array.isArray).flat()
    const preferred=['DieselGameBoxTall','OfferImageTall','DieselGameBox','OfferImageWide','Thumbnail']
    const art=preferred.map(type=>images.find(i=>i?.type===type)?.url)
    add(item.description||item.title,item.catalogItemId||item.offerId,[...art,item.imageUrl,item.image?.url,item.image,item.thumbnail,...images.map(i=>i?.url)])
    // Only classify explicit product-type fields. A title is not evidence that
    // an order was for a base game, extension or consumable.
    const rawKind=String(item.productType||item.offerType||'').toLowerCase().replace(/[^a-z]/g,'')
    const kind=['game','basegame'].includes(rawKind)?'game':
      ['dlc','addon','expansion'].includes(rawKind)?'dlc':
      ['currency','consumable','subscription','inapp'].includes(rawKind)?'other':undefined
    if(kind){const entry=games.get(String(item.catalogItemId||item.offerId));if(!entry.productKind)entry.productKind=kind}
    // Only provider-returned product URL/slug, never infer an Epic store page
    // from a Steam title or an opaque order id.
    const entry=games.get(String(item.catalogItemId||item.offerId))
    // Only explicit per-product statistics. Order totals and paid amounts are not catalogue value.
    const validStat=(v,max=100000000)=>Number.isSafeInteger(v)&&v>=0&&v<=max
    const duration=productMinutes(item)
    if(validStat(duration)&&entry.minutes==null)entry.minutes=duration
    const xp=item.earnedXP??item.unlockedXP,cap=item.totalXP
    if(validStat(xp)&&entry.points==null&&(cap==null||(validStat(cap)&&cap>=xp))){
     entry.points=xp
     if(cap!=null)entry.maxPoints=cap
    }
    if(validStat(item.achievementsUnlocked,100000)&&validStat(item.achievementsTotal,100000)&&item.achievementsUnlocked<=item.achievementsTotal&&entry.earned==null){
     entry.earned=item.achievementsUnlocked;entry.total=item.achievementsTotal
    }
    if(item.currencyCode==='CNY'&&validStat(item.listPriceInCents)&&entry.listCNY==null)entry.listCNY=item.listPriceInCents
    const rawURL=item.productUrl||item.storeUrl
    const slug=item.productSlug
    const raw=typeof rawURL==='string'?rawURL:typeof slug==='string'&&/^[A-Za-z0-9_-]+$/.test(slug)?'https://store.epicgames.com/p/'+slug:undefined
    if(raw){
     try{
      const url=new URL(raw)
      if(url.origin==='https://store.epicgames.com'&&!url.username&&!url.password&&
        /^\/(?:[a-z]{2}(?:-[A-Za-z]{2})?\/)?p\/[A-Za-z0-9_-]+\/?$/.test(url.pathname)){
       if(!entry.epicStoreURL)entry.epicStoreURL=url.origin+url.pathname
      }
     }catch{}
    }
   }
  }
  // Some responses place product activity beside the order list. Only
  // accept explicit product keys and units, never a loose title match.
  for(const stat of Array.isArray(data.gameStats)?data.gameStats.slice(0,10000):[]){
   const key=stat?.catalogItemId??stat?.offerId
   const entry=key!=null?games.get(String(key)):null
   if(!entry||entry.minutes!=null)continue
   const duration=productMinutes(stat)
   if(Number.isSafeInteger(duration)&&duration>=0&&duration<=100000000)entry.minutes=duration
  }
  token=data.nextPageToken??data.pagination?.nextPageToken??envelope.nextPageToken
  if(page>0&&!data.orders.length)throw Error('pagination')
  if(token==null||token===''){
   if(data.hasMore===true||data.pagination?.hasMore===true||envelope.hasMore===true)throw Error('pagination')
   break
  }
  if(typeof token!=='string'||token.length>4096||!data.orders.length)throw Error('pagination')
  if(seen.has(token)||page===199)throw Error('pagination')
  seen.add(token)
 }
}else throw Error('origin')
checkCancelled()
return JSON.stringify([...games.values()])

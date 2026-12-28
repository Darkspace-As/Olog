// Exercise the embedded WebKit extractor without a network or store account.
const {readFileSync} = require('node:fs')
const {join} = require('node:path')
const vm = require('node:vm')
const assert = require('node:assert/strict')
const source = readFileSync(join(__dirname, '../../ios/Library/ConsoleBoard.swift'), 'utf8')
const extractor = new vm.Script(source.split('static let script = #"""')[1].split('"""#')[0])

function card(href, title, innerText, dataset = {}) {
    const image = {src:'https://static.example.com/art.jpg', getAttribute:() => null}
    return {href, dataset, innerText, getAttribute:() => null,
        querySelector:selector => selector === 'img' ? image : {textContent:title}}
}

for (const [host, base] of [
    ['www.xbox.com', '/en-US/games/store/'],
    ['www.nintendo.com', '/us/store/products/'],
    ['store.playstation.com', '/en-us/product/'],
    ['store.playstation.com', '/en-us/concept/']
]) {
    const origin = 'https://' + host
    function read(links) {
        return JSON.parse(extractor.runInNewContext({
            URL, location:{origin, href:origin + '/'}, document:{querySelectorAll:() => links}
        }, {timeout:1000}))
    }
    const offers = read([
        card(base + 'alpha?preview=true', 'Alpha', 'Save 50%\n$19.99\n$9.99', {saleEnd:'1900000000'}),
        card(base + 'alpha#again', 'Duplicate', '$0.01'),
        card(base + 'beta', 'Beta', 'Free to play'),
        card(base + 'third', 'Third', 'No price'),
        card('https://unknown.example.com' + base + 'away', 'external', '$2'),
        card('/en-us/support', 'support', 'support')
    ])
    assert.deepEqual(offers.map(row => row.title), ['Alpha', 'Beta', 'Third'])
    assert.equal(offers[0].href, origin + base + 'alpha')
    assert.deepEqual(offers.map(row => row.cents), [999, 0, null])
    assert.equal(offers[0].original, 1999)
    assert.equal(offers[0].discount, 50)
    assert.equal(offers[0].end, 1900000000)
    assert.equal(read([]).length, 0)
    assert.equal(read(Array.from({length:84}, (_, i) => card(base + i, 'Item ' + i, '$0.99'))).length, 60)
}
console.log('PASS: console storefront fixtures')

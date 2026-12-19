'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const {suggestWithGemini} = require('../src/gemini_copilot');
const catalogue = [
  {id:'milk',name:'Milk',unit:'1 litre',category:'Dairy',status:'active',merchantApproved:true,pricePaise:6800,availableStock:4},
  {id:'hidden',name:'Hidden',unit:'1',status:'active',merchantApproved:false,pricePaise:100,availableStock:4},
  {id:'empty',name:'Out',unit:'1',status:'active',merchantApproved:true,pricePaise:100,availableStock:0},
];
test('Gemini suggestions use approved in-stock server products and prices', async () => {
  const fetchImpl = async (_, request) => {
    const body = JSON.parse(request.body);
    assert.match(body.contents[0].parts[0].text, /Milk/);
    assert.doesNotMatch(body.contents[0].parts[0].text, /Hidden/);
    return {ok:true,json:async () => ({candidates:[{content:{parts:[{text:JSON.stringify({productIds:['milk','hidden','invented','empty','milk']})}]}}]})};
  };
  assert.deepEqual(await suggestWithGemini({question:'Breakfast ideas',catalogue,apiKey:'test',fetchImpl}), [{id:'milk',name:'Milk',unit:'1 litre',pricePaise:6800}]);
});
test('fails closed when provider is unavailable or configuration missing', async () => {
  await assert.rejects(suggestWithGemini({question:'Milk',catalogue,apiKey:''}));
  await assert.rejects(suggestWithGemini({question:'Milk',catalogue,apiKey:'test',fetchImpl:async()=>({ok:false})}));
});
test('enrich: true returns enriched server recommendation fields', async () => {
  const richCatalogue = [{
    id: 'milk',
    name: 'Milk',
    unit: '1 litre',
    category: 'Dairy',
    status: 'active',
    merchantApproved: true,
    pricePaise: 6800,
    mrpPaise: 7500,
    availableStock: 4,
    imagePath: 'merchant_images/m1/milk.png',
    sampleAsset: null,
    sampleIcon: 'dairy',
  }];
  const fetchImpl = async () => ({
    ok: true,
    json: async () => ({candidates: [{content: {parts: [{text: JSON.stringify({productIds: ['milk']})}]}}]}),
  });
  const res = await suggestWithGemini({question: 'Morning milk', catalogue: richCatalogue, apiKey: 'test', fetchImpl, enrich: true});
  assert.deepEqual(res, [{
    id: 'milk',
    name: 'Milk',
    unit: '1 litre',
    pricePaise: 6800,
    mrpPaise: 7500,
    category: 'Dairy',
    availableStock: 4,
    imagePath: 'merchant_images/m1/milk.png',
    sampleAsset: null,
    sampleIcon: 'dairy',
  }]);
});
test('returns empty array without calling provider for empty or unavailable catalogue', async () => {
  let called = false;
  const fetchImpl = async () => {
    called = true;
    throw new Error('Should not be called');
  };
  assert.deepEqual(await suggestWithGemini({question: 'Breakfast', catalogue: [], apiKey: 'test', fetchImpl}), []);
  assert.deepEqual(
    await suggestWithGemini({
      question: 'Breakfast',
      catalogue: [{id: 'x', name: 'X', status: 'active', merchantApproved: false, pricePaise: 100, availableStock: 5}],
      apiKey: 'test',
      fetchImpl,
    }),
    [],
  );
  assert.equal(called, false);
});
test('rejects invalid JSON, malformed payload, and invalid inputs', async () => {
  await assert.rejects(
    suggestWithGemini({
      question: 'Milk',
      catalogue,
      apiKey: 'test',
      fetchImpl: async () => ({ok: true, json: async () => ({candidates: [{content: {parts: [{text: '{bad json'}]}}]})}),
    }),
    /invalid response/,
  );
  await assert.rejects(
    suggestWithGemini({
      question: 'Milk',
      catalogue,
      apiKey: 'test',
      fetchImpl: async () => ({ok: true, json: async () => ({candidates: [{content: {parts: [{text: '{"productIds":"milk"}'}]}}]})}),
    }),
    /invalid response/,
  );
  await assert.rejects(
    suggestWithGemini({
      question: 'Milk',
      catalogue,
      apiKey: 'test',
      fetchImpl: async () => ({ok: true, json: async () => ({candidates: []})}),
    }),
    /invalid response/,
  );
  await assert.rejects(suggestWithGemini({question: 'a', catalogue, apiKey: 'test'}));
  await assert.rejects(suggestWithGemini({question: 'a'.repeat(301), catalogue, apiKey: 'test'}));
  await assert.rejects(suggestWithGemini({question: 'Milk', catalogue, apiKey: 'test', model: 'other-model'}));
  await assert.rejects(suggestWithGemini({question: 'Milk', catalogue: 'bad', apiKey: 'test'}));
});
test('deduplicates catalogue in O(N) and caps prompt payload at 100 items', async () => {
  const bigCatalogue = [];
  for (let i = 0; i < 120; i++) {
    const item = {
      id: `item_${i}`,
      name: `Item ${i}`,
      unit: '1',
      category: 'Grocery',
      status: 'active',
      merchantApproved: true,
      pricePaise: 1000 + i,
      availableStock: 2,
    };
    bigCatalogue.push(item);
    if (i < 10) bigCatalogue.push({...item, name: `Dup ${i}`});
  }
  let sentCount = 0;
  let firstName = '';
  const fetchImpl = async (_url, request) => {
    const prompt = JSON.parse(request.body).contents[0].parts[0].text;
    const jsonPart = prompt.split('\nCatalogue: ')[1];
    const parsed = JSON.parse(jsonPart);
    sentCount = parsed.length;
    firstName = parsed[0].name;
    assert.equal(new Set(parsed.map((x) => x.id)).size, parsed.length);
    return {
      ok: true,
      json: async () => ({candidates: [{content: {parts: [{text: JSON.stringify({productIds: ['item_0']})}]}}]}),
    };
  };
  const res = await suggestWithGemini({question: 'Items please', catalogue: bigCatalogue, apiKey: 'test', fetchImpl});
  assert.equal(sentCount, 100);
  assert.equal(firstName, 'Item 0');
  assert.equal(res[0].id, 'item_0');
});

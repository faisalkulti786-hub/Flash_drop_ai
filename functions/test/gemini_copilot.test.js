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

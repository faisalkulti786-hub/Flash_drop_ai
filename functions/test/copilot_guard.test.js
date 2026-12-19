const test = require('node:test');
const assert = require('node:assert/strict');
const {groundRecommendations} = require('../src/copilot_guard');
test('only returns available approved catalogue entries with server prices', () => {
  const catalogue = [{id:'a',name:'Rice',unit:'1 kg',pricePaise:12000,status:'active',availableStock:1,merchantApproved:true},{id:'b',name:'Milk',unit:'1 l',pricePaise:5000,status:'active',availableStock:0,merchantApproved:true},{id:'c',name:'Bread',unit:'1',pricePaise:4000,status:'paused',availableStock:3,merchantApproved:true},{id:'d',name:'Tea',unit:'1',pricePaise:3000,status:'active',availableStock:3,merchantApproved:false}];
  assert.deepEqual(groundRecommendations(['unknown','a','a','b','c','d'],catalogue),[{id:'a',name:'Rice',unit:'1 kg',pricePaise:12000}]);
  assert.throws(() => groundRecommendations(null,catalogue));
});

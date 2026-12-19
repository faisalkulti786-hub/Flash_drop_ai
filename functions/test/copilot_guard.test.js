const test = require('node:test');
const assert = require('node:assert/strict');
const {
  MAX_RECOMMENDATIONS,
  filterValidCatalogue,
  groundRecommendations,
  enrichRecommendations,
} = require('../src/copilot_guard');
test('only returns available approved catalogue entries with server prices', () => {
  const catalogue = [{id:'a',name:'Rice',unit:'1 kg',pricePaise:12000,status:'active',availableStock:1,merchantApproved:true},{id:'b',name:'Milk',unit:'1 l',pricePaise:5000,status:'active',availableStock:0,merchantApproved:true},{id:'c',name:'Bread',unit:'1',pricePaise:4000,status:'paused',availableStock:3,merchantApproved:true},{id:'d',name:'Tea',unit:'1',pricePaise:3000,status:'active',availableStock:3,merchantApproved:false}];
  assert.deepEqual(groundRecommendations(['unknown','a','a','b','c','d'],catalogue),[{id:'a',name:'Rice',unit:'1 kg',pricePaise:12000}]);
  assert.throws(() => groundRecommendations(null,catalogue));
});
test('filterValidCatalogue drops invalid prices, empty ids, and duplicates', () => {
  assert.equal(MAX_RECOMMENDATIONS, 5);
  const catalogue = [
    {id: 'ok', name: 'First', unit: '1 kg', pricePaise: 1000, status: 'active', availableStock: 2, merchantApproved: true},
    {id: 'ok', name: 'Duplicate', unit: '1 kg', pricePaise: 9999, status: 'active', availableStock: 2, merchantApproved: true},
    {id: '', name: 'EmptyId', unit: '1', pricePaise: 1000, status: 'active', availableStock: 2, merchantApproved: true},
    {id: 'zero', name: 'Zero', unit: '1', pricePaise: 0, status: 'active', availableStock: 2, merchantApproved: true},
    {id: 'neg', name: 'Neg', unit: '1', pricePaise: -50, status: 'active', availableStock: 2, merchantApproved: true},
    {id: 'flt', name: 'Float', unit: '1', pricePaise: 12.5, status: 'active', availableStock: 2, merchantApproved: true},
    {id: 'str', name: 'Str', unit: '1', pricePaise: '100', status: 'active', availableStock: 2, merchantApproved: true},
    null,
  ];
  const valid = filterValidCatalogue(catalogue);
  assert.equal(valid.length, 1);
  assert.equal(valid[0].name, 'First');
  assert.throws(() => filterValidCatalogue('invalid'));
});
test('caps recommendations at 5 by default and enriches valid items with defaults', () => {
  const catalogue = Array.from({length: 8}, (_, i) => ({
    id: `p${i}`,
    name: `Item ${i}`,
    unit: '1 pack',
    pricePaise: 5000 + i * 100,
    mrpPaise: i === 0 ? 6000 : (i === 1 ? 3000 : undefined),
    category: i === 0 ? 'Dairy' : undefined,
    imagePath: i === 0 ? 'merchant_images/m1/p0.png' : 123,
    sampleAsset: i === 0 ? 'assets/p0.png' : null,
    sampleIcon: i === 0 ? 'milk' : undefined,
    status: 'active',
    availableStock: 3,
    merchantApproved: true,
  }));
  const ids = [...catalogue.map((c) => c.id)];
  const enriched = enrichRecommendations(ids, catalogue);
  assert.equal(enriched.length, 5);
  assert.deepEqual(enriched[0], {
    id: 'p0',
    name: 'Item 0',
    unit: '1 pack',
    pricePaise: 5000,
    mrpPaise: 6000,
    category: 'Dairy',
    availableStock: 3,
    imagePath: 'merchant_images/m1/p0.png',
    sampleAsset: 'assets/p0.png',
    sampleIcon: 'milk',
  });
  assert.equal(enriched[1].mrpPaise, 5100);
  assert.equal(enriched[1].category, '');
  assert.equal(enriched[1].imagePath, null);
  assert.equal(enriched[1].sampleAsset, null);
  assert.equal(enriched[1].sampleIcon, null);

  assert.equal(groundRecommendations(ids, catalogue, 2).length, 2);
  assert.equal(groundRecommendations(ids, catalogue, 0).length, 5);
  assert.equal(groundRecommendations(['', 42, 'p0'], catalogue).length, 1);
});

'use strict';
const MAX_RECOMMENDATIONS = 5;

function isValidCatalogueItem(item) {
  return (
    Boolean(item) &&
    typeof item === 'object' &&
    typeof item.id === 'string' &&
    item.id.length > 0 &&
    item.merchantApproved === true &&
    item.status === 'active' &&
    Number.isSafeInteger(item.pricePaise) &&
    item.pricePaise > 0 &&
    Number.isInteger(item.availableStock) &&
    item.availableStock > 0
  );
}

function resolveCap(maxResults) {
  return Number.isInteger(maxResults) && maxResults > 0 && maxResults <= 100
    ? maxResults
    : MAX_RECOMMENDATIONS;
}

function filterValidCatalogue(catalogue) {
  if (!Array.isArray(catalogue)) throw new Error('Invalid recommendations.');
  const seen = new Set();
  const valid = [];
  for (const item of catalogue) {
    if (!isValidCatalogueItem(item) || seen.has(item.id)) continue;
    seen.add(item.id);
    valid.push(item);
  }
  return valid;
}

function selectGroundedItems(requestedIds, catalogue, maxResults = MAX_RECOMMENDATIONS) {
  if (!Array.isArray(requestedIds) || !Array.isArray(catalogue)) throw new Error('Invalid recommendations.');
  const byId = new Map();
  for (const item of catalogue) {
    if (isValidCatalogueItem(item) && !byId.has(item.id)) {
      byId.set(item.id, item);
    }
  }
  const unique = [...new Set(requestedIds.filter((id) => typeof id === 'string' && id.length > 0))].slice(0, resolveCap(maxResults));
  return unique.filter((id) => byId.has(id)).map((id) => byId.get(id));
}

// Restrict recommendations to current, server-loaded catalogue records.
function groundRecommendations(requestedIds, catalogue, maxResults = MAX_RECOMMENDATIONS) {
  return selectGroundedItems(requestedIds, catalogue, maxResults).map((item) => ({
    id: item.id,
    name: item.name,
    unit: item.unit,
    pricePaise: item.pricePaise,
  }));
}

function enrichRecommendations(requestedIds, catalogue, maxResults = MAX_RECOMMENDATIONS) {
  return selectGroundedItems(requestedIds, catalogue, maxResults).map((item) => ({
    id: item.id,
    name: item.name,
    unit: item.unit,
    pricePaise: item.pricePaise,
    mrpPaise: Number.isSafeInteger(item.mrpPaise) && item.mrpPaise >= item.pricePaise ? item.mrpPaise : item.pricePaise,
    category: typeof item.category === 'string' ? item.category : '',
    availableStock: item.availableStock,
    imagePath: typeof item.imagePath === 'string' ? item.imagePath : null,
    sampleAsset: typeof item.sampleAsset === 'string' ? item.sampleAsset : null,
    sampleIcon: typeof item.sampleIcon === 'string' ? item.sampleIcon : null,
  }));
}

module.exports = {
  MAX_RECOMMENDATIONS,
  filterValidCatalogue,
  groundRecommendations,
  enrichRecommendations,
};

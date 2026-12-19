'use strict';
// Restrict recommendations to current, server-loaded catalogue records.
function groundRecommendations(requestedIds, catalogue) {
  if (!Array.isArray(requestedIds) || !Array.isArray(catalogue)) throw new Error('Invalid recommendations.');
  const byId = new Map(catalogue.filter((item) => typeof item.id === 'string' && item.merchantApproved === true && item.status === 'active' && Number.isSafeInteger(item.pricePaise) && item.pricePaise > 0 && Number.isInteger(item.availableStock) && item.availableStock > 0).map((item) => [item.id,item]));
  const unique = [...new Set(requestedIds.filter((id) => typeof id === 'string'))].slice(0, 5);
  return unique.filter((id) => byId.has(id)).map((id) => { const item = byId.get(id); return {id:item.id,name:item.name,unit:item.unit,pricePaise:item.pricePaise}; });
}
module.exports = {groundRecommendations};

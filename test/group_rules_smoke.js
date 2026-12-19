// Runs against the Firebase emulators, never against the live database.
const project = 'demo-flashdrop';
const base = `http://127.0.0.1:8080/v1/projects/${project}/databases/(default)/documents`;
async function signup(email) {
  const response = await fetch('http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/accounts:signUp?key=test', {
    method: 'POST', headers: {'Content-Type': 'application/json'}, body: JSON.stringify({email, password: 'testing-password', returnSecureToken: true})
  });
  if (!response.ok) throw new Error(`sign up: ${await response.text()}`);
  return response.json();
}
async function commit(token, writes, expected) {
  const result = await fetch(`${base}:commit`, {method: 'POST', headers: {'Content-Type': 'application/json', Authorization: `Bearer ${token}`}, body: JSON.stringify({writes})});
  if (result.ok !== expected) throw new Error(`commit returned ${result.status}: ${await result.text()}`);
}
const resource = `projects/${project}/databases/(default)/documents`;
const group = `${resource}/groups/test-group`;
const timestamp = {fieldPath: 'createdAt', setToServerValue: 'REQUEST_TIME'};
async function main() {
  const a = await signup('one@example.com');
  const b = await signup('two@example.com');
  const profile = `${resource}/customer_profiles/${a.localId}`;
  const profileFields = {name: {stringValue: 'Sample Person'}, phone: {stringValue: '9999999999'}, address: {stringValue: 'Sample address'}, instructions: {stringValue: ''}};
  await commit(a.idToken, [{update: {name: profile, fields: profileFields}, updateTransforms: [{fieldPath: 'updatedAt', setToServerValue: 'REQUEST_TIME'}]}], true);
  const profileRead = async (token) => fetch(`${base}/customer_profiles/${a.localId}`, {headers: {Authorization: `Bearer ${token}`}});
  if (!(await profileRead(a.idToken)).ok || (await profileRead(b.idToken)).ok) throw new Error('Profile privacy check failed');
  await commit(a.idToken, [{update: {name: profile, fields: {...profileFields, role: {stringValue: 'admin'}}}, updateTransforms: [{fieldPath: 'updatedAt', setToServerValue: 'REQUEST_TIME'}]}], false);
  await commit(b.idToken, [{update: {name: profile, fields: profileFields}, updateTransforms: [{fieldPath: 'updatedAt', setToServerValue: 'REQUEST_TIME'}]}], false);
  const savedAddress = `${profile}/addresses/home`;
  const addressFields = {label:{stringValue:'Home'},address:{stringValue:'12 Sample Street, Sample City'},instructions:{stringValue:'Test note'}};
  await commit(a.idToken, [{update:{name:savedAddress,fields:addressFields},updateTransforms:[{fieldPath:'updatedAt',setToServerValue:'REQUEST_TIME'}]}], true);
  const addressRead = (token) => fetch(`${base}/customer_profiles/${a.localId}/addresses/home`, {headers:{Authorization:`Bearer ${token}`}});
  if (!(await addressRead(a.idToken)).ok || (await addressRead(b.idToken)).ok) throw Error('Saved address privacy check failed');
  await commit(b.idToken, [{delete:savedAddress}], false);
  await commit(a.idToken, [{delete:savedAddress}], true);
  await commit(a.idToken, [
    {update: {name: group, fields: {name: {stringValue: 'Neighbour pantry'}, target: {integerValue: '3'}, ownerId: {stringValue: a.localId}}}, updateTransforms: [timestamp]},
    {update: {name: `${group}/members/${a.localId}`, fields: {}}, updateTransforms: [{fieldPath: 'joinedAt', setToServerValue: 'REQUEST_TIME'}]},
  ], true);
  await commit(b.idToken, [{update: {name: `${group}/members/${b.localId}`, fields: {}}, updateTransforms: [{fieldPath: 'joinedAt', setToServerValue: 'REQUEST_TIME'}]}], true);
  await commit(b.idToken, [{delete: `${group}/members/${a.localId}`}], false);
  await commit(b.idToken, [{delete: `${group}/members/${b.localId}`}], true);
  await commit(b.idToken, [{update: {name: group, fields: {name: {stringValue: 'Changed'}}}}], false);
  const order = `${resource}/users/${a.localId}/order_previews/test-order`;
  const fields = {status: {stringValue: 'preview'}, recipient: {stringValue: 'Sample Person'}, phone: {stringValue: '9999999999'}, address: {stringValue: '12 Sample Street, Sample City'}, payment: {stringValue: 'Cash on delivery'}, total: {integerValue: '49'}, items: {arrayValue: {values: [{mapValue: {fields: {name: {stringValue: 'Bananas'}, price: {integerValue: '49'}, quantity: {integerValue: '1'}}}}]}}};
  await commit(a.idToken, [{update: {name: order, fields}, updateTransforms: [timestamp]}], true);
  const read = async (token) => fetch(`${base}/users/${a.localId}/order_previews/test-order`, {headers: {Authorization: `Bearer ${token}`}});
  if (!(await read(a.idToken)).ok || (await read(b.idToken)).ok) throw new Error('Order privacy check failed');
  await commit(b.idToken, [{update: {name: `${resource}/users/${a.localId}/order_previews/forged`, fields}, updateTransforms: [timestamp]}], false);
  await commit(a.idToken, [{update: {name: order, fields: {status: {stringValue: 'delivered'}}}}], false);
  console.log('Group creation, joining, leaving and access restrictions passed.');
  console.log('Order preview creation, privacy and status restrictions passed.');
}
main().catch(error => { console.error(error); process.exitCode = 1; });

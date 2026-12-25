// Local Flutter integration fixture. No real database, accounts or external listeners.
const fs = require('node:fs');
const path = require('node:path');
const { randomUUID } = require('node:crypto');
const { createApplication } = require(path.resolve(process.argv[2], 'src/server'));
const dir = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'xc-detach-'));
const app = createApplication({dataDir:dir});
async function run() {
  const password = randomUUID();
  app.store.createAccount('tester', password);
  const url = await app.listen();
  await require(path.resolve(process.argv[2], 'test/invite-fixture')).installInvites(app);
  const mint = async () => (await app.access.adminGenerateInvite(app.testAdminToken, {kind:'create'})).code;
  const lines = require('node:readline').createInterface({input:process.stdin});
  process.stdout.write(JSON.stringify({url,password,first:await mint(),second:await mint()})+'\n');
  for await (const action of lines) {
    if (action !== 'delete') break;
    await app.deleteRoom(app.testAdminToken, 'FIRST');
  }
}
run().finally(async () => {await app.close();fs.rmSync(dir,{recursive:true,force:true});});

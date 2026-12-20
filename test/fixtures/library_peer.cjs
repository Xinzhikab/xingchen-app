'use strict';
const path=require('node:path');
const {DatabaseSync}=require('node:sqlite');
const {createApplication}=require(path.resolve('../xingchen-server/src/server'));
const dataDir=process.argv[2];
const app=createApplication({dataDir,sourceV2Options:{
  openlist:{baseUrl:'https://synthetic.invalid/',rootPrefix:'/rooms'},
  drivePairing:{readToken:'synthetic',request:async()=>({code:200})}
}});
for(const account of ['owner','reader'])app.store.createAccount(account,'synthetic-password');
for(const id of ['RONE','RTWO'])app.store.state.rooms[id]={
  id,name:id,owner:'owner',roomAdmins:[],type:'ordinary',maxUsers:9,accessGeneration:'epoch-'+id,queue:[],chat:[],
  playback:{fileId:'',revision:0,isPlaying:false,currentTime:0,playbackRate:1}
};
const db=new DatabaseSync(path.join(dataDir,'room-drives.sqlite'));
const work='12345678-1234-1234-1234-123456789abc';
db.prepare('INSERT INTO works VALUES(?,?,?,?)').run(work,'tv:1','Synthetic','{"title":"Synthetic"}');
db.prepare('INSERT INTO room_works VALUES(?,?,?)').run('RONE','epoch-RONE',work);
for(const n of [1,2])db.prepare("INSERT INTO library_progress VALUES('owner','','',?,?,?,?)").run(work,'ep'+n,n*12,100+n);
db.close();
app.listen().then(url=>console.log(url));
process.stdin.once('data',async()=>{await app.close();process.exit(0);});

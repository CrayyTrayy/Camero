const {spawn,execFileSync}=require('child_process'),net=require('net'),crypto=require('crypto'),assert=require('assert');
const h=+process.argv[3]||1080,width=h*16/9,fps=60;
const wait=t=>new Promise(r=>setTimeout(r,t));
function reply(c,body){
 const xml=Buffer.from('<plist version="1.0"><dict>'+body+'</dict></plist>'),header=Buffer.alloc(16);
 header.writeUInt32LE(xml.length+16);header[4]=1;header[8]=8;header[12]=1;
 c.write(Buffer.concat([header,xml]));
}
let stats,child,seen,match,sendMedia;
const mode=process.argv[5]||"usb";
let queries=0;
const dns=require('dgram').createSocket('udp4');
dns.on('message',(msg,peer)=>{
  assert(msg.includes(Buffer.from('_camero4'))&&msg.includes(Buffer.from('_tcp')));
  queries++;
  let response=Buffer.concat([msg,Buffer.from([192,12,0,12,0,1,0,0,0,60,0,9,6]),Buffer.from("iPhone"),Buffer.from([192,12])]);
  response[2]=132;response[7]=1;
  dns.send(response,peer.port,peer.address)
});
let cable=mode!=="auto",usbClient,usbChecks=0,lanChecks=0;
function handle(c,usb){
 if(!usb)lanChecks++;
 let stage=usb?0:1,secret,resolve=s=>{sendMedia=s;if(usb)usbClient=c};
 c.setNoDelay(true);c.on('error',()=>{});
 let input=Buffer.alloc(0),rx,tx,received=0,sent=0;
 const nonce=i=>{const b=Buffer.alloc(12);b.writeUInt32BE(i,8);return b};
 function send(data){
 const aes=crypto.createCipheriv('aes-256-gcm',tx,nonce(sent++));
 const header=Buffer.alloc(4);header.writeUInt32BE(data.length+16);
 c.write(Buffer.concat([header,aes.update(data),aes.final(),aes.getAuthTag()]))
 }
 
 
 c.on('data',data=>{
 input=Buffer.concat([input,data]);
  if(stage===0){
 if(input.length<16||input.length<input.readUInt32LE())return;
 let req=input.subarray(16).toString();input=Buffer.alloc(0);
 if(req.includes('ListDevices')){
 usbChecks++;
 if(!cable){reply(c,'<key>DeviceList</key><array/>');return}
 reply(c,'<key>DeviceList</key><array><dict><key>DeviceID</key><integer>77</integer><key>Properties</key><dict><key>ConnectionType</key><string>USB</string></dict></dict></array>');return}
 assert(req.includes('Connect')&&req.includes('<integer>77</integer>')&&req.includes('<integer>'+((18765>>8)+(18765%256)*256)+'</integer>'));
 reply(c,'<key>Number</key><integer>0</integer>');stage=1;return
 }
 if(stage===1){
 if(input.length<69)return;
 assert.equal(input.subarray(0,4).toString(),'CMU2');
 const pc=input.subarray(4,69);input=input.subarray(69);
 const ec=crypto.createECDH('prime256v1'),pub=ec.generateKeys(),salt=crypto.createHash('sha256').update(pc).update(pub).digest();
 secret=crypto.hkdfSync('sha256',ec.computeSecret(pc),salt,'Camero2-USB',32);
 match=String(crypto.createHmac('sha256',secret).update('Camero2-match').digest().readUInt32BE()%1000000).padStart(6,'0');
 c.write(pub);stage=2;
 }
 if(!rx){
 if(input.length<32)return;
 const own=crypto.randomBytes(32),salt=Buffer.concat([input.subarray(0,32),own]);input=input.subarray(32);
 c.write(own);
 const derive=info=>crypto.hkdfSync('sha256',secret,salt,info,32);
 rx=derive('Camero1-PC');tx=derive('Camero1-iOS')
 }
 while(input.length>=4&&input.length>=4+input.readUInt32BE()){
 const size=input.readUInt32BE(),packet=input.subarray(4,size+4);input=input.subarray(4+size);
 const aes=crypto.createDecipheriv('aes-256-gcm',rx,nonce(received++));aes.setAuthTag(packet.subarray(-16));
 const body=Buffer.concat([aes.update(packet.subarray(0,-16)),aes.final()]);
 if(body[0]===10)setTimeout(()=>{assert.equal(seen,match);send(Buffer.from([11]))},800);
 if(body[0]===5)send(body);
 if(body[0]===4){let s=JSON.parse(body.subarray(1));if(s.height===h&&s.fps===fps)resolve(send)}
 }
 })

}
const server=net.createServer(c=>handle(c,true)),lan=net.createServer(c=>handle(c,false));
 const video=execFileSync('ffmpeg',['-loglevel','error','-f','lavfi','-i','testsrc2=size='+width+'x'+h+':rate='+fps,'-frames:v','12','-c:v','libx264','-profile:v','high','-preset','ultrafast','-tune','zerolatency','-x264-params','aud=1:keyint=12:repeat-headers=1','-f','h264','pipe:1'],{windowsHide:true,maxBuffer:16000000});
 const offsets=[];
 for(let i=0;i<video.length-5;i++)if(video.readUInt32BE(i)===1&&(video[i+4]&31)===9)offsets.push(i);
 const frames=offsets.map((start,i)=>Buffer.concat([Buffer.from([i?2:1]),video.subarray(start+6,offsets[i+1])]));
 assert.equal(frames.length,12);
 assert.equal(frames[0][5]&31,7);

async function run(){
 dns.bind(28767,'127.0.0.1');server.listen(28765,'127.0.0.1');lan.listen(18766,'127.0.0.1');
 child=spawn(process.argv[2],['--usb'],{windowsHide:true,env:{...process.env,CAMERO_LAB_HEIGHT:String(h),CAMERO_LAB_MODE:mode}});
 child.stderr.pipe(process.stderr);
 require('readline').createInterface({input:child.stdout}).on('line',s=>{if(s.startsWith('{')){stats=JSON.parse(s);if(stats.code)seen=stats.code;if(stats.error)console.log(stats.error)}});
 for(let i=0;i<150&&!sendMedia;i++){if(child.exitCode!==null)throw Error('app exit '+child.exitCode);await wait(100)}
 assert(sendMedia,'no stream');
 async function expect(kind){
    for(let i=0;i<120;i++){
        if(stats.kind===kind&&sendMedia){console.log("active",kind);return}
        await wait(100)
    }
    throw Error("expected "+kind+" got "+JSON.stringify(stats))
 }
 await expect(mode==="usb"?"USB":"Wi-Fi");
 if(mode==="auto"){
    cable=true;sendMedia=null;await expect("USB");
    cable=false;sendMedia=null;usbClient.destroy();await expect("Wi-Fi")
 }
 if(mode==="wifi"||mode==="manual")assert.equal(usbChecks,0);
 if(mode==="wifi"||mode==="auto")assert(queries>0);else assert.equal(queries,0);
 console.log("Bonjour queries",queries);
 if(mode==="usb")assert.equal(lanChecks,0);
 const start=performance.now(),duration=+process.argv[4]||12,counts=[];
 for(let i=0;i<duration*fps;i++){
 if(i%fps===0)counts.push(stats.frames);
 sendMedia(frames[i%12]);await wait(Math.max(0,start+(i+1)*1000/fps-performance.now()))
 }
 await wait(350);counts.push(stats.frames);
 console.log('LOOPBACK ONLY',width,h,stats.engine,'match',seen===match,'frames',stats.frames,'of',duration*fps,'intervals',counts.slice(1).map((n,i)=>n-counts[i]));
 assert(stats.frames>10&&!stats.error)
}
run().then(()=>{child.kill();process.exit(0)},e=>{console.error(e);child?.kill();process.exit(1)});



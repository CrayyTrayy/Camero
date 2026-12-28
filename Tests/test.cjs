const {spawn,execFileSync}=require('child_process'),{chromium}=require('playwright-core'),net=require('net'),crypto=require('crypto'),{PNG}=require('pngjs'),jsQR=require('jsqr'),assert=require('assert'),path=require('path');
const base=path.resolve(__dirname,'..');
const exe=process.argv[2]||path.join(base,'out','Camero.exe');
const mode=process.argv[3]||'1080-30';
const [h,fps]=mode.split('-').map(Number);
const width=h*16/9;
const wait=t=>new Promise(r=>setTimeout(r,t));
const child=spawn(exe,['--headless'],{windowsHide:true});
let browser,phone;
const timeout=setTimeout(()=>{child.kill();process.exit(2)},60000);
child.stderr.pipe(process.stderr);
child.once('exit',c=>{if(c)console.error('server exit',c)});
async function run(){
 const url=await new Promise(resolve=>child.stdout.on('data',b=>{let m=b.toString().match(/http[^\s]+/);if(m)resolve(m[0])}));
 const [addr,key]=url.split('#');
 assert.equal((await fetch(addr+'status')).status,403);
 const img=PNG.sync.read(Buffer.from(await (await fetch(addr+'qr?k='+key)).arrayBuffer()));
 const pair=JSON.parse(jsQR(new Uint8ClampedArray(img.data),img.width,img.height).data);
 assert(pair.hosts.length);
 browser=await chromium.launch({channel:'chrome',headless:true,args:['--autoplay-policy=no-user-gesture-required']});
 const page=await browser.newPage({viewport:{width:1380,height:960}});
 const errors=[];
 page.on('pageerror',e=>{errors.push(e.message);console.log('ERROR',e.message)});
 await page.goto(url);
 await page.selectOption('#mode',mode);
 await page.click('#sound');
 await page.click('#virtual');if(process.env.ECO)await page.click('#eco');
 const video=execFileSync('ffmpeg',['-loglevel','error','-f','lavfi','-i','testsrc2=size='+width+'x'+h+':rate='+fps,'-frames:v','12','-c:v','libx264','-profile:v','high','-preset','ultrafast','-tune','zerolatency','-x264-params','aud=1:keyint=12:repeat-headers=1','-f','h264','pipe:1'],{windowsHide:true,maxBuffer:16000000});
 const offsets=[];
 for(let i=0;i<video.length-5;i++)if(video.readUInt32BE(i)===1&&(video[i+4]&31)===9)offsets.push(i);
 const frames=offsets.map((start,i)=>Buffer.concat([Buffer.from([i?2:1]),video.subarray(start+6,offsets[i+1])]));
 assert.equal(frames.length,12);
 assert.equal(frames[0][5]&31,7);
 async function connect(){
 const c=phone=net.connect(18764,pair.hosts[0]);
 c.setNoDelay(true);
 let input=Buffer.alloc(0),rx,tx,received=0,sent=0;
 const nonce=i=>{const b=Buffer.alloc(12);b.writeUInt32BE(i,8);return b};
 function send(data){
 const aes=crypto.createCipheriv('aes-256-gcm',tx,nonce(sent++));
 const header=Buffer.alloc(4);header.writeUInt32BE(data.length+16);
 c.write(Buffer.concat([header,aes.update(data),aes.final(),aes.getAuthTag()]))
 }
 return await new Promise((resolve,reject)=>{
 c.on('error',reject);
 c.on('data',data=>{
 input=Buffer.concat([input,data]);
 if(!rx){
 if(input.length<32)return;
 const own=crypto.randomBytes(32),salt=Buffer.concat([input.subarray(0,32),own]);input=input.subarray(32);
 c.write(own);
 const derive=info=>crypto.hkdfSync('sha256',Buffer.from(pair.secret,'base64'),salt,info,32);
 rx=derive('Camero1-PC');tx=derive('Camero1-iOS')
 }
 while(input.length>=4&&input.length>=4+input.readUInt32BE()){
 const size=input.readUInt32BE(),packet=input.subarray(4,size+4);input=input.subarray(4+size);
 const aes=crypto.createDecipheriv('aes-256-gcm',rx,nonce(received++));aes.setAuthTag(packet.subarray(-16));
 const body=Buffer.concat([aes.update(packet.subarray(0,-16)),aes.final()]);
 if(body[0]===10)send(Buffer.from([11]));
 if(body[0]===5)send(body);
 if(body[0]===4){let s=JSON.parse(body.subarray(1));if(s.height===h&&s.fps===fps)resolve(send)}
 }
 })
 })
 }
 let send=await connect();
 await wait(100);
 phone.destroy();await wait(300);send=await connect();
 const audio=Buffer.alloc(1925);audio[0]=3;audio.writeUInt32BE(48000,1);
 const start=performance.now();
 for(let i=0;i<fps*5;i++){
 if(i===fps*4)console.log(await (await fetch(addr+"status?k="+key)).json());send(frames[i%12]);send(audio);await wait(Math.max(0,start+(i+1)*1000/fps-performance.now()))
 }
 let stats=await page.evaluate(()=>({meter:document.querySelector('#meter').textContent,notice:document.querySelector('#warn').textContent,link:document.querySelector('#state').value,rtt:document.querySelector('#mux').textContent,audio:clock>0,buffer:!!yuv,native,previous}));
 console.log(stats,errors);
 await page.screenshot({path:path.join(base,'preview.png')});
 assert(stats.meter.includes(width+' × '+h));assert(stats.audio);assert(stats.link.includes('Wi-Fi'));assert(!errors.length);
 assert(+stats.meter.match(/([0-9.]+) FPS$/)[1]>0);
}
run().catch(e=>{console.error(e);process.exitCode=1}).finally(async()=>{phone?.destroy();await browser?.close();child.kill();clearTimeout(timeout)});





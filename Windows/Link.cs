using System.Buffers.Binary;
using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Xml;
using System.Xml.Linq;
using System.Threading.Channels;
using static System.Buffers.Binary.BinaryPrimitives;

sealed class Wire(NetworkStream net,byte[] master): IDisposable
{
    AesGcm? tx,rx;
    ulong sent,received;
    public async Task Handshake(CancellationToken ct)
    {
        byte[] salt=RandomNumberGenerator.GetBytes(64);
        await net.WriteAsync(salt.AsMemory(0,32),ct);
        await net.ReadExactlyAsync(salt.AsMemory(32),ct);
        AesGcm Derive(string info)=>new(HKDF.DeriveKey(HashAlgorithmName.SHA256,master,32,salt,Encoding.UTF8.GetBytes(info)),16);
        tx=Derive("Camero1-PC");rx=Derive("Camero1-iOS");
        await Send([10],ct);
        var hello=await Read(ct);
        if(hello.Length!=1||hello[0]!=11)throw new InvalidDataException();
    }
    static byte[] Nonce(ulong seq){var n=new byte[12];WriteUInt64BigEndian(n.AsSpan(4),seq);return n;}
    public async Task Send(byte[] plain,CancellationToken ct)
    {
        var frame=new byte[20+plain.Length];
        WriteInt32BigEndian(frame,plain.Length+16);
        tx!.Encrypt(Nonce(sent++),plain,frame.AsSpan(4,plain.Length),frame.AsSpan(4+plain.Length));
        await net.WriteAsync(frame,ct);
    }
    public async Task<byte[]> Read(CancellationToken ct)
    {
        byte[] header=new byte[4];
        await net.ReadExactlyAsync(header,ct);
        int n=ReadInt32BigEndian(header);
        if(n<17||n>12_000_000)throw new InvalidDataException();
        var ciphertext=System.Buffers.ArrayPool<byte>.Shared.Rent(n);
        try{
            await net.ReadExactlyAsync(ciphertext.AsMemory(0,n),ct);
            var plain=GC.AllocateUninitializedArray<byte>(n-16);
            rx!.Decrypt(Nonce(received++),ciphertext.AsSpan(0,n-16),ciphertext.AsSpan(n-16,16),plain);
            return plain;
        }finally{System.Buffers.ArrayPool<byte>.Shared.Return(ciphertext);}
    }
    public void Dispose(){tx?.Dispose();rx?.Dispose();}
}

static class AppleMux
{
#if CABLE_LAB
    const int Port=28765;
#else
    const int Port=27015;
#endif
    static async Task<XDocument> Request(TcpClient client,string type,string fields,CancellationToken ct)
    {
        var s=client.GetStream();
        var xml=Encoding.UTF8.GetBytes($"<?xml version=\"1.0\"?><plist version=\"1.0\"><dict><key>MessageType</key><string>{type}</string><key>ClientVersionString</key><string>Camero 1</string><key>ProgName</key><string>Camero</string><key>kLibUSBMuxVersion</key><integer>3</integer>{fields}</dict></plist>");
        byte[] h=new byte[16];
        WriteInt32LittleEndian(h,16+xml.Length);h[4]=1;h[8]=8;h[12]=1;
        await s.WriteAsync(h,ct);await s.WriteAsync(xml,ct);await s.ReadExactlyAsync(h,ct);
        int count=ReadInt32LittleEndian(h)-16;
        if(count<1||count>1048576||h[8]!=8)throw new InvalidDataException();
        var reply=new byte[count];await s.ReadExactlyAsync(reply,ct);
        using var reader=XmlReader.Create(new MemoryStream(reply),new XmlReaderSettings{DtdProcessing=DtdProcessing.Ignore,XmlResolver=null});
        return XDocument.Load(reader);
    }
    static XElement? Value(XElement? dict,string key)=>dict?.Elements("key").FirstOrDefault(k=>k.Value==key)?.ElementsAfterSelf().FirstOrDefault();
    public static async Task<int[]> Devices(CancellationToken ct)
    {
        using var c=new TcpClient();await c.ConnectAsync(IPAddress.Loopback,Port,ct);
        var list=await Request(c,"ListDevices","",ct);
        return Value(list.Root?.Element("dict"),"DeviceList")?.Elements("dict")
         .Where(d=>Value(Value(d,"Properties"),"ConnectionType")?.Value=="USB")
         .Select(d=>int.Parse(Value(d,"DeviceID")!.Value)).ToArray()??[];
    }
    public static async Task Open(TcpClient c,int id,CancellationToken ct)
    {
        await c.ConnectAsync(IPAddress.Loopback,Port,ct);
        var result=await Request(c,"Connect",$"<key>DeviceID</key><integer>{id}</integer><key>PortNumber</key><integer>{ReverseEndianness((ushort)18765)}</integer>",ct);
        if(Value(result.Root?.Element("dict"),"Number")?.Value!="0")throw new IOException();
    }
}

sealed class FrameGap {
    long last;
    int max;
    public void Mark(){
        long now=Environment.TickCount64, prev=Interlocked.Exchange(ref last,now);
        if(prev==0)return;
        int delta=(int)Math.Clamp(now-prev,0,60000);
        int old;
        do{old=Volatile.Read(ref max);if(old>=delta)return;}
        while(Interlocked.CompareExchange(ref max,delta,old)!=old);
    }
    public int Take()=>Interlocked.Exchange(ref max,0);
}
sealed class Link
{
    public readonly FrameGap InGap=new(),DecodeGap=new(),OutputGap=new();
    readonly ECDiffieHellman identity=ECDiffieHellman.Create(ECCurve.NamedCurves.nistP256);
    public volatile string Match="",Report="";
    public Action? AudioStop;
    public Action<byte[]>? Audio,Media,Remote;
    public volatile Dictionary<string,double> Live=new();
    public long Bytes;
    public int Received;
    public volatile int ModeBits=-1;
    volatile int explicitLenses;
    public event Action? LensesChanged;
    public int AvailableLenses {
        get{
            int known=explicitLenses,bits=ModeBits;
            if(known!=0)return known;
            if(bits<=0)return 7;
            return ((bits&63)!=0?1:0)|((bits&4032)!=0?2:0)|((bits&258048)!=0?4:0);
        }
    }
    void SetModes(int value){
        int previous=AvailableLenses;
        if(value<0)explicitLenses=0;
        ModeBits=value;
        if(previous!=AvailableLenses)LensesChanged?.Invoke();
    }
    public int Latency=>rtt;
    public string Connected=>active==null?"":usb?"USB":"Wi-Fi";
    volatile string androidUsb="";
    readonly Queue<string> usbHistory=new();
    volatile string usbLog="USB · ще немає подій";
    public string UsbLog=>usbLog;
    string previousUsb="";
    void TraceUsb(string message){
        lock(usbHistory){
            if(message==previousUsb)return;
            previousUsb=message;
            if(usbHistory.Count>=18)usbHistory.Dequeue();
            usbHistory.Enqueue($"{DateTime.Now:HH:mm:ss}  {message}");
            usbLog=string.Join("\n",usbHistory);
        }
    }
    public string Message=>mux+"  "+androidUsb+"  "+Network;
    public volatile string Network="";
    public volatile string Address="";
    TcpClient? matching;
    readonly object gate=new();
    volatile TcpClient? active;
    volatile bool usb;
    volatile string mux="Пошук USB…";
    volatile int rtt=-1;
    volatile byte[]? settings;
    public Channel<byte[]>? DirectFrames;
    public int Delivered,Decoded;
    public volatile string DecoderError="",Engine="";
    public string Status=>JsonSerializer.Serialize(new{link=active==null?"":usb?"USB":"Wi-Fi",mux,rtt,engine=Engine,frames=Delivered,error=DecoderError});
    public void Control(byte[] data){if(data.Length<=4096)settings=[4,..data];}
    public async Task Run(int mode,string address,CancellationToken ct){
        mux=mode==2?"":"Пошук USB…";
        Network=mode==1?"":"Пошук Wi-Fi…";
        var cable=mode==2?Task.CompletedTask:Task.WhenAll(USB(ct),AndroidCable(mode==1,ct));
        var lan=mode==1?Task.CompletedTask:Wifi(address,mode==0,ct);
        try{await Task.WhenAll(cable,lan);}catch(OperationCanceledException) when(ct.IsCancellationRequested){}
    }
    async Task Wifi(string address,bool auto,CancellationToken ct){
        if(auto)await Task.Delay(1200,ct);
        int cursor=0;
        while(!ct.IsCancellationRequested){
            try{
                if(active==null&&matching==null){
                    var ips=await Discovery.Find(address,ct);
                    Network=ips.Length==0?(address.Length>0?"Перевірте локальну IP-адресу":"Пошук телефона · Wi-Fi"):"Wi-Fi · "+string.Join(", ",ips.Select(a=>a.ToString()));
                    for(int i=0;i<ips.Length&&active==null&&matching==null;i++){
                        var ip=ips[(cursor++ & int.MaxValue)%ips.Length];
                        using var client=new TcpClient();
                        try{
                            using var open=CancellationTokenSource.CreateLinkedTokenSource(ct);open.CancelAfter(1600);
                            await client.ConnectAsync(ip,18766,open.Token);
                            if(active==null&&matching==null)await Session(client,false,ct);
                        }catch(Exception e) when(e is SocketException or IOException or OperationCanceledException){
                            Network="Телефон не відповідає · "+ip;
                        }
                    }
                }
            }catch(Exception ex) when(!ct.IsCancellationRequested){Network="Wi-Fi · "+ex.Message;}
            await Task.Delay(1100,ct);
        }
    }
    async Task<byte[]> Pair(Stream net,CancellationToken ct)
    {
        var q=identity.ExportParameters(false).Q;
        byte[] local=[4,..q.X!,..q.Y!];
        await net.WriteAsync("CMU2"u8.ToArray(),ct);
        await net.WriteAsync(local,ct);
        byte[] pub=new byte[65];
        await net.ReadExactlyAsync(pub,ct);
        if(pub[0]!=4)throw new InvalidDataException();
        using var remote=ECDiffieHellman.Create(new ECParameters{Curve=ECCurve.NamedCurves.nistP256,Q=new ECPoint{X=pub[1..33],Y=pub[33..]}});
        byte[] raw=identity.DeriveRawSecretAgreement(remote.PublicKey);
        byte[] salt=SHA256.HashData((byte[])[..local,..pub]);
        var key=HKDF.DeriveKey(HashAlgorithmName.SHA256,raw,32,salt,"Camero2-USB"u8.ToArray());
        CryptographicOperations.ZeroMemory(raw);
        var check=HMACSHA256.HashData(key,"Camero2-match"u8);
        Match=(ReadUInt32BigEndian(check)%1000000).ToString("D6");
        return key;
    }
    public async Task USB(CancellationToken ct)
    {
        while(!ct.IsCancellationRequested){
            try{
                using var timeout=CancellationTokenSource.CreateLinkedTokenSource(ct);
                timeout.CancelAfter(2000);
                var ids=await AppleMux.Devices(timeout.Token);
                mux=ids.Length==0?"USB · пристроїв немає":"USB · знайдено "+ids.Length;
                foreach(var id in ids){
                    using var client=new TcpClient();
                    try{
                        using var open=CancellationTokenSource.CreateLinkedTokenSource(ct);open.CancelAfter(2000);
                        await AppleMux.Open(client,id,open.Token);
                        await Session(client,true,ct);
                    }catch(Exception) when(!ct.IsCancellationRequested){}
                }
            }catch(Exception) when(!ct.IsCancellationRequested){mux="Служба Apple USB недоступна";}
            await Task.Delay(2000,ct);
        }
    }
    async Task AndroidCable(bool explicitUsb,CancellationToken ct)
    {
        while(!ct.IsCancellationRequested){
#if !CABLE_LAB
            if(!usb&&matching==null){
                try{
                    using var cable=new AndroidUsb(TraceUsb);
                    if(cable.Open(explicitUsb,ct)){
                        androidUsb="Android USB · AOA відкрито, натисніть «Підключити» на телефоні";
                        TraceUsb(androidUsb);
                        await cable.Bridge((client,token)=>Session(client,true,token,usbAccessory:true),ct);
                    }else if(explicitUsb){
                        androidUsb="Android USB · "+cable.Status;
                    }else{
                        androidUsb="Android USB · для першого підключення виберіть USB";
                    }
                }catch(Exception ex) when(ex is IOException or DllNotFoundException or BadImageFormatException or EntryPointNotFoundException){
                    androidUsb=ex is IOException?ex.Message:"Android USB · відсутня бібліотека libusb";
                }
                TraceUsb(androidUsb);
            }
#endif
            await Task.Delay(1500,ct);
        }
    }
    async Task Session(TcpClient c,bool wired,CancellationToken shutdown,bool usbAccessory=false)
    {
        using var lifetime=CancellationTokenSource.CreateLinkedTokenSource(shutdown);
        var ct=lifetime.Token;
        using(c)try{
            c.NoDelay=true;
            using var auth=CancellationTokenSource.CreateLinkedTokenSource(ct);auth.CancelAfter(usbAccessory?45000:4000);
            lock(gate){
                if(shutdown.IsCancellationRequested||active!=null&&(!wired||usb))return;
                if(matching!=null)return;
                matching=c;
            }
            using var stop=shutdown.Register(c.Close);
            if(usbAccessory)TraceUsb("Очікування ключа телефона");
            var master=await Pair(c.GetStream(),auth.Token);
            if(usbAccessory)TraceUsb("Очікування підтвердження коду");
            auth.CancelAfter(45000);
            using var wire=new Wire(c.GetStream(),master);
            await wire.Handshake(auth.Token);
            if(usbAccessory)TraceUsb("USB · сеанс підтверджено");

            lock(gate){
                if(matching==c){Match="";matching=null;}
                if(shutdown.IsCancellationRequested||active!=null&&(!wired||usb))return;
                Address=wired?"USB":((IPEndPoint)c.Client.RemoteEndPoint!).Address.ToString();
                active?.Close();active=c;usb=wired;rtt=-1;SetModes(-1);
            }
            long lastVideo=Environment.TickCount64;var outgoing=Task.Run(async()=>{
                try{
                    byte[]? last=null;long next=0,recovery=-9000;
                    while(!ct.IsCancellationRequested){
                        var current=settings;
                        if(current!=null&&current!=last){await wire.Send(current,ct);last=current;}
                        long now=Environment.TickCount64;
                        long idle=now-Interlocked.Read(ref lastVideo);
                        if(idle>5000 && Live.ContainsKey("android") && now-recovery>8000){
                            recovery=now;await wire.Send([9],ct);
                        }
                        if(idle>18000)break;
                        if(now>=next){await wire.Send([5,..BitConverter.GetBytes(now)],ct);next=now+1000;}
                        await Task.Delay(40,ct);
                    }
                }finally{c.Close();}
            });
            try{
                while(!ct.IsCancellationRequested&&active==c){
                    using var deadline=CancellationTokenSource.CreateLinkedTokenSource(ct);deadline.CancelAfter(15000);
                    byte[] data=await wire.Read(deadline.Token);
                    if(data[0]==5&&data.Length==9)rtt=(int)(Environment.TickCount64-BitConverter.ToInt64(data,1));
                    else if(data[0]==13&&data.Length==2&&data[1] is >0 and <=7){
                        lock(gate)if(active==c){
                            int previous=AvailableLenses;
                            explicitLenses=data[1];
                            if(previous!=AvailableLenses)LensesChanged?.Invoke();
                        }
                    }
                    else if(data[0]==12&&data.Length is >=2 and <=7){
                        if(int.TryParse(Encoding.ASCII.GetString(data,1,data.Length-1),System.Globalization.NumberStyles.None,System.Globalization.CultureInfo.InvariantCulture,out int mask)&&mask<262144){
                            lock(gate){if(active==c)SetModes(mask);}
                        }
                    }
                    else if(data[0]==7&&data.Length<=4096)Remote?.Invoke(data[1..]);
                    else if(data[0]==8&&data.Length<=4096){
                        try{Live=JsonSerializer.Deserialize<Dictionary<string,double>>(data.AsSpan(1))??new();}catch(JsonException){}
                    }
                    else if(data[0] is 1 or 2 or 3 or 6){
                        if(data[0] is 1 or 2)Interlocked.Exchange(ref lastVideo,Environment.TickCount64);
                        if(data[0] is 1 or 2){Interlocked.Add(ref Bytes,data.Length);InGap.Mark();Interlocked.Increment(ref Received);}
                        if(data[0] is 1 or 2 or 3)Media?.Invoke(data);
                        if(data[0]==6)Report=Encoding.UTF8.GetString(data,1,Math.Min(data.Length-1,512));
                        if(data[0]==3)Audio?.Invoke(data);
                        if(data[0] is 1 or 2)DirectFrames?.Writer.TryWrite(data);
                    }
                }
            }finally{lifetime.Cancel();try{await outgoing;}catch{}}
        }catch(Exception e) when(e is IOException or CryptographicException or SocketException or OperationCanceledException or ObjectDisposedException or InvalidDataException or ArgumentException){if(usbAccessory)TraceUsb("Сеанс завершено · "+e.GetType().Name);}
        finally{lock(gate){
            if(matching==c){Match="";matching=null;}
            if(active==c){active=null;SetModes(-1);AudioStop?.Invoke();Live=new();usb=false;rtt=-1;Report="";Address="";}
        }}
    }
}





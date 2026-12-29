using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text;

sealed class AndroidUsb : IDisposable
{
    const int UsbDkBackend=1, Timeout=-7, ChunkSize=16384;
    const ushort Google=0x18d1;
    static readonly ushort[] phoneVendors=[Google,0x2717,0x04e8,0x22b8,0x12d1,0x2a70,0x22d9,0x0e8d,0x1004,0x0bb4,0x2d95];
    const string Library="libusb-1.0.dll";
    nint context,handle;
    int claimed=-1;
    byte input,output;

    readonly Action<string> trace;
    public AndroidUsb(Action<string> log)
    {
        trace=log;
        if(libusb_init(out context)!=0)throw new IOException("Camero не вдалося відкрити USB.");
        if(libusb_set_option(context,UsbDkBackend)!=0){
            Dispose();
            throw new IOException("Встановіть UsbDk для Android USB.");
        }
    }

    public bool Open(bool allowSwitch,CancellationToken ct)
    {
        nint count=libusb_get_device_list(context,out nint devices);
        if(count<0)throw new IOException("Не вдалося перелічити USB-пристрої.");
        try{
            for(int pass=0;pass<2;pass++){
                if(pass==1&&!allowSwitch)break;
                var descriptor=new byte[18];
                for(int i=0;i<count;i++){
                    ct.ThrowIfCancellationRequested();
                    nint device=Marshal.ReadIntPtr(devices,i*IntPtr.Size);
                    if(libusb_get_device_descriptor(device,descriptor)!=0)continue;
                    ushort vendor=(ushort)(descriptor[8]|descriptor[9]<<8);
                    int product=descriptor[10]|descriptor[11]<<8;
                    bool accessory=vendor==Google&&product is 0x2d00 or 0x2d01;
                    if(pass==0?!accessory:accessory||!phoneVendors.Contains(vendor)||descriptor[4] is not (0 or 0xef or 0xff))continue;
                    trace($"VID {vendor:X4} · PID {product:X4} · "+(accessory?"AOA":"запит AOA"));
                    int open=libusb_open(device,out nint candidate);
                    if(open!=0){
                        trace($"libusb_open: {open}");
                        if(accessory)throw new IOException($"Android USB · AOA виявлено, помилка відкриття {open}");
                        continue;
                    }
                    bool keep=false;
                    try{
                        if(accessory){
                            if(!CachedEndpoints(device,candidate)&&!FindEndpoints(candidate))throw new IOException("Android USB · AOA без доступної пари каналів");
                            trace($"Інтерфейс {claimed} · IN {input:X2} · OUT {output:X2}");
                            handle=candidate;keep=true;return true;
                        }
                        if(StartAccessory(candidate)){Status="перемикання в режим аксесуара";return false;}
                        Status="немає відповіді AOA, перевірте режим USB";
                    }finally{if(!keep)libusb_close(candidate);}
                }
            }
            return false;
        }finally{libusb_free_device_list(devices,1);}
    }

    bool StartAccessory(nint device)
    {
        var protocol=new byte[2];
        int version=libusb_control_transfer(device,0xc0,51,0,0,protocol,2,500);
        trace($"AOA 51 · код {version} · версія {protocol[0]}");
        if(version!=2||protocol[0]==0&&protocol[1]==0)return false;
        string[] fields=["Camero","Camero Studio","USB camera and microphone","1","https://github.com/CrayyTrayy/Camero","Camero"];
        for(ushort i=0;i<fields.Length;i++){
            byte[] data=Encoding.UTF8.GetBytes(fields[i]+'\0');
            int sent=libusb_control_transfer(device,0x40,52,0,i,data,(ushort)data.Length,500);
            if(sent!=data.Length){trace($"AOA 52 · поле {i} · код {sent}");return false;}
        }
        int result=libusb_control_transfer(device,0x40,53,0,0,[],0,1000);
        trace($"AOA 53 · код {result}");return result is 0 or -4;
    }

    public string Status { get; private set; }="телефон не виявлено, перевірте кабель даних";

    // UsbDk can provide cached descriptors even when a fresh GET_DESCRIPTOR stalls.
    [StructLayout(LayoutKind.Sequential)] struct Config {
        public byte length,type; public ushort total; public byte count,value,index,attributes,power;
        public nint interfaces,extra; public int extraLength;
    }
    [StructLayout(LayoutKind.Sequential)] struct Interface {
        public nint alternatives; public int count;
    }
    [StructLayout(LayoutKind.Sequential)] struct Alternate {
        public byte length,type,number,alternate,count,kind,sub,protocol,index;
        public nint endpoints,extra; public int extraLength;
    }
    [StructLayout(LayoutKind.Sequential)] struct Endpoint {
        public byte length,type,address,attributes; public ushort packet;
        public byte interval,refresh,sync; public nint extra; public int extraLength;
    }
    [DllImport(Library,CallingConvention=CallingConvention.Cdecl)] static extern int libusb_get_config_descriptor(nint device,byte index,out nint config);
    [DllImport(Library,CallingConvention=CallingConvention.Cdecl)] static extern void libusb_free_config_descriptor(nint config);
    static T Item<T>(nint data,int index) where T:struct => Marshal.PtrToStructure<T>(data+index*Marshal.SizeOf<T>());
    bool CachedEndpoints(nint device,nint candidate){
        if(libusb_get_config_descriptor(device,0,out var ptr)!=0||ptr==0)return false;
        try{
            var cfg=Item<Config>(ptr,0);
            for(int i=0;cfg.interfaces!=0&&i<cfg.count;i++){
                var iface=Item<Interface>(cfg.interfaces,i);
                for(int j=0;iface.alternatives!=0&&j<iface.count;j++){
                    var alt=Item<Alternate>(iface.alternatives,j);
                    if(alt.alternate!=0||alt.kind!=255||alt.sub!=255||alt.protocol!=0)continue;
                    input=output=0;
                    for(int e=0;alt.endpoints!=0&&e<alt.count;e++){
                        var ep=Item<Endpoint>(alt.endpoints,e);
                        if((ep.attributes&3)!=2)continue;
                        if((ep.address&128)!=0)input=ep.address;else output=ep.address;
                    }
                    if(input==0||output==0)continue;
                    int rc=libusb_claim_interface(candidate,alt.number);
                    if(rc!=0)throw new IOException($"Android USB · не вдалося зайняти канал AOA ({rc})");
                    claimed=alt.number;return true;
                }
            }
            return false;
        }finally{libusb_free_config_descriptor(ptr);}
    }

    bool FindEndpoints(nint device)
    {
        var header=new byte[9];
        if(libusb_control_transfer(device,0x80,6,0x0200,0,header,9,750)!=9)return false;
        int size=header[2]|header[3]<<8;
        if(size<9||size>16384)return false;
        var config=new byte[size];
        int count=libusb_control_transfer(device,0x80,6,0x0200,0,config,(ushort)size,750);
        int number=-1;
        for(int offset=0;offset+2<=count;){
            int length=config[offset],type=config[offset+1];
            if(length<2||offset+length>count)break;
            if(type==4&&length>=9){
                number=config[offset+3]==0&&config[offset+5]==0xff&&config[offset+6]==0xff&&config[offset+7]==0
                    ?config[offset+2]:-1;
                input=output=0;
            }else if(type==5&&length>=7&&number>=0&&(config[offset+3]&3)==2){
                byte address=config[offset+2];
                if((address&0x80)!=0)input=address;else output=address;
                if(input!=0&&output!=0){
                    if(libusb_claim_interface(device,number)!=0)return false;
                    claimed=number;return true;
                }
            }
            offset+=length;
        }
        return false;
    }

    public async Task Bridge(Func<TcpClient,CancellationToken,Task> session,CancellationToken ct)
    {
        using var listener=new TcpListener(IPAddress.Loopback,0);
        listener.Start(1);
        using var client=new TcpClient();
        await client.ConnectAsync((IPEndPoint)listener.LocalEndpoint,ct);
        using var pump=await listener.AcceptTcpClientAsync(ct);
        listener.Stop();
        pump.NoDelay=true;
        using var stop=CancellationTokenSource.CreateLinkedTokenSource(ct);
        using var close=stop.Token.Register(pump.Close);
        var stream=pump.GetStream();
        var fromPhone=Task.Run(()=>Receive(stream,stop.Token),CancellationToken.None);
        var toPhone=Task.Run(()=>Send(stream,stop.Token),CancellationToken.None);
        var paired=session(client,stop.Token);
        var first=await Task.WhenAny(fromPhone,toPhone,paired);
        stop.Cancel();
        try{await Task.WhenAll(fromPhone,toPhone,paired);}
        catch(Exception e) when(e is OperationCanceledException or IOException or ObjectDisposedException or SocketException){}
        if(!ct.IsCancellationRequested&&first.IsFaulted)throw new IOException("Android USB · "+first.Exception!.GetBaseException().Message);
    }

    bool firstRead,firstWrite;
    void Receive(NetworkStream stream,CancellationToken ct)
    {
        var buffer=new byte[ChunkSize];
        while(!ct.IsCancellationRequested){
            int result=libusb_bulk_transfer(handle,input,buffer,buffer.Length,out int received,500);
            if(received>0&&!firstRead){firstRead=true;trace($"Перший пакет IN · {received} Б");}
            if(received>0)stream.Write(buffer,0,received);
            if(result!=0&&result!=Timeout)throw new IOException($"USB read {result}");
        }
    }

    void Send(NetworkStream stream,CancellationToken ct)
    {
        var buffer=new byte[ChunkSize];
        while(!ct.IsCancellationRequested){
            int count=stream.Read(buffer);
            if(count==0)return;
            int result=libusb_bulk_transfer(handle,output,buffer,count,out int sent,4000);
            if(!firstWrite){firstWrite=true;trace($"Перший пакет OUT · {sent}/{count} Б · код {result}");}
            if(result!=0||sent!=count)throw new IOException($"USB write {result}");
        }
    }

    public void Dispose()
    {
        if(handle!=0){if(claimed>=0)libusb_release_interface(handle,claimed);libusb_close(handle);handle=0;}
        if(context!=0){libusb_exit(context);context=0;}
    }

    [DllImport(Library,CallingConvention=CallingConvention.Cdecl)] static extern int libusb_init(out nint ctx);
    [DllImport(Library,CallingConvention=CallingConvention.Cdecl)] static extern int libusb_set_option(nint ctx,int option);
    [DllImport(Library,CallingConvention=CallingConvention.Cdecl)] static extern void libusb_exit(nint ctx);
    [DllImport(Library,CallingConvention=CallingConvention.Cdecl)] static extern nint libusb_get_device_list(nint ctx,out nint list);
    [DllImport(Library,CallingConvention=CallingConvention.Cdecl)] static extern void libusb_free_device_list(nint list,int unref);
    [DllImport(Library,CallingConvention=CallingConvention.Cdecl)] static extern int libusb_get_device_descriptor(nint device,[Out] byte[] descriptor);
    [DllImport(Library,CallingConvention=CallingConvention.Cdecl)] static extern int libusb_open(nint device,out nint handle);
    [DllImport(Library,CallingConvention=CallingConvention.Cdecl)] static extern void libusb_close(nint handle);
    [DllImport(Library,CallingConvention=CallingConvention.Cdecl)] static extern int libusb_claim_interface(nint device,int number);
    [DllImport(Library,CallingConvention=CallingConvention.Cdecl)] static extern int libusb_release_interface(nint device,int number);
    [DllImport(Library,CallingConvention=CallingConvention.Cdecl)] static extern int libusb_control_transfer(nint handle,byte type,byte request,ushort value,ushort index,[In,Out] byte[] data,ushort length,uint timeout);
    [DllImport(Library,CallingConvention=CallingConvention.Cdecl)] static extern int libusb_bulk_transfer(nint handle,byte endpoint,[In,Out] byte[] data,int length,out int transferred,uint timeout);
}

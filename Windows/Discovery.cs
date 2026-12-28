using System.Buffers.Binary;
using System.Net;
using System.Net.Sockets;
using System.Net.NetworkInformation;
using System.Text;

static class Discovery
{
    const string Service="_camero4._tcp.local";
#if CABLE_LAB
    static readonly IPEndPoint Group=new(IPAddress.Loopback,28767);
#else
    static readonly IPEndPoint Group=new(IPAddress.Parse("224.0.0.251"),5353);
#endif
    static bool Private(IPAddress ip){
        if(ip.AddressFamily!=AddressFamily.InterNetwork)return false;
        var a=ip.GetAddressBytes();
        return a[0]==10||a[0]==172&&a[1]>=16&&a[1]<32||a[0]==192&&a[1]==168||a[0]==169&&a[1]==254;
    }
    static bool Local(UnicastIPAddressInformation net,IPAddress other){
#if CABLE_LAB
        if(IPAddress.IsLoopback(net.Address)&&IPAddress.IsLoopback(other))return true;
#endif
        if(!Private(other)||net.Address.Equals(other))return false;
        var a=net.Address.GetAddressBytes();var b=other.GetAddressBytes();var mask=net.IPv4Mask.GetAddressBytes();
        for(int i=0;i<4;i++)if((a[i]&mask[i])!=(b[i]&mask[i]))return false;
        return true;
    }
    // RFC 6762 legacy unicast query from an ephemeral port, compatible with Bonjour on Windows.
    static byte[] Query(){
        var data=new List<byte>(new byte[12]);data[5]=1;
        foreach(var label in Service.Split('.')){data.Add((byte)label.Length);data.AddRange(Encoding.ASCII.GetBytes(label));}
        data.AddRange([0,0,12,0,1]);return data.ToArray();
    }
    static string Name(byte[] b,ref int pos){
        int offset=pos;bool jumped=false;var labels=new List<string>();
        for(int hops=0;hops<32&&offset<b.Length;hops++){
            int len=b[offset++];
            if(len==0){if(!jumped)pos=offset;return string.Join(".",labels);}
            if((len&192)==192&&offset<b.Length){
                if(!jumped)pos=offset+1;
                jumped=true;offset=((len&63)<<8)|b[offset];continue;
            }
            if(len>63||offset+len>b.Length)break;
            labels.Add(Encoding.UTF8.GetString(b,offset,len));offset+=len;
        }
        throw new InvalidDataException();
    }
    internal static bool IsCamero(byte[] b){
        if(b.Length<12||(b[2]&128)==0)return false;
        int U(int n)=>BinaryPrimitives.ReadUInt16BigEndian(b.AsSpan(n,2));
        int pos=12;
        try{
            for(int i=0;i<U(4);i++){Name(b,ref pos);pos+=4;}
            for(int i=0;i<U(6)+U(8)+U(10);i++){
                var name=Name(b,ref pos);
                if(pos+10>b.Length)return false;
                int type=U(pos),len=U(pos+8),start=pos+10;
                if(start+len>b.Length)return false;
                if(type==12&&name.Equals(Service,StringComparison.OrdinalIgnoreCase)&&
                    (U(pos+4)!=0||U(pos+6)!=0)){
                    var target=Name(b,ref start);
                    if(target.EndsWith("."+Service,StringComparison.OrdinalIgnoreCase))return true;
                }
                pos+=10+len;
            }
        }catch(InvalidDataException){}
        return false;
    }
    static async Task<IPAddress[]> Browse(UnicastIPAddressInformation nic,CancellationToken ct){
        HashSet<IPAddress> results=[];
        try{
            using var udp=new UdpClient(new IPEndPoint(nic.Address,0));
            udp.Client.SetSocketOption(SocketOptionLevel.IP,SocketOptionName.MulticastInterface,nic.Address.GetAddressBytes());
            udp.Client.SetSocketOption(SocketOptionLevel.IP,SocketOptionName.MulticastTimeToLive,255);
            await udp.SendAsync(Query(),Group,ct);
            using var deadline=CancellationTokenSource.CreateLinkedTokenSource(ct);deadline.CancelAfter(1150);
            while(!deadline.IsCancellationRequested){
                var reply=await udp.ReceiveAsync(deadline.Token);
                if(reply.RemoteEndPoint.Port==Group.Port&&Local(nic,reply.RemoteEndPoint.Address)&&IsCamero(reply.Buffer))
                    results.Add(reply.RemoteEndPoint.Address);
            }
        }catch(Exception e) when(e is SocketException or OperationCanceledException){}
        return results.ToArray();
    }
    static async Task<IPAddress[]> LocateAndroid(UnicastIPAddressInformation nic,CancellationToken ct){
        HashSet<IPAddress> result=[];
        try{
            using var udp=new UdpClient(new IPEndPoint(nic.Address,0)){EnableBroadcast=true};
            byte[] host=nic.Address.GetAddressBytes(), mask=nic.IPv4Mask.GetAddressBytes();
            for(int i=0;i<4;i++)host[i]|=(byte)~mask[i];
            string token=Guid.NewGuid().ToString("N");
            byte[] query=Encoding.ASCII.GetBytes("Camero-Discover/1 "+token);
            byte[] answer=Encoding.ASCII.GetBytes("Camero-Phone/1 "+token);
            using var limit=CancellationTokenSource.CreateLinkedTokenSource(ct);
            limit.CancelAfter(900);
            foreach(var target in new[]{new IPAddress(host),IPAddress.Broadcast}){
                try{await udp.SendAsync(query,new IPEndPoint(target,18767),limit.Token);}catch(SocketException){}
            }
            while(!limit.IsCancellationRequested){
                var reply=await udp.ReceiveAsync(limit.Token);
                if(reply.RemoteEndPoint.Port==18767 && reply.Buffer.SequenceEqual(answer) && Local(nic,reply.RemoteEndPoint.Address))
                    result.Add(reply.RemoteEndPoint.Address);
            }
        }catch(Exception e)when(e is SocketException or OperationCanceledException){}
        return result.ToArray();
    }
    public static async Task<IPAddress[]> Find(string manual,CancellationToken ct){
#if CABLE_LAB
        if(manual=="127.0.0.1")return [IPAddress.Loopback];
        if(manual==""){
            var loop=NetworkInterface.GetAllNetworkInterfaces().SelectMany(n=>n.GetIPProperties().UnicastAddresses).First(n=>n.Address.Equals(IPAddress.Loopback));
            return await Browse(loop,ct);
        }
#endif
        var nets=NetworkInterface.GetAllNetworkInterfaces().Where(n=>n.OperationalStatus==OperationalStatus.Up&&
            n.NetworkInterfaceType is NetworkInterfaceType.Ethernet or NetworkInterfaceType.Wireless80211)
            .SelectMany(n=>n.GetIPProperties().UnicastAddresses).Where(a=>Private(a.Address)).ToArray();
        if(manual.Length!=0)return IPAddress.TryParse(manual,out var ip)&&nets.Any(n=>Local(n,ip))?[ip]:[];
        return (await Task.WhenAll(nets.SelectMany(n=>new[]{Browse(n,ct),LocateAndroid(n,ct)}))).SelectMany(a=>a).Distinct().ToArray();
    }
}

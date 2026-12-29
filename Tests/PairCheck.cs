using var cts=new CancellationTokenSource(TimeSpan.FromSeconds(12));
var link=new Link();
var audio=new TaskCompletionSource<byte[]>();
link.Audio=b=>audio.TrySetResult(b);
link.Control([42]);var session=link.Run(2,"127.0.0.1",cts.Token);
string code="";
while(!audio.Task.IsCompleted||link.Latency<0){
 if(link.Match.Length==6)code=link.Match;
 await Task.Delay(2,cts.Token);
}
if(!File.Exists("match.txt")||File.ReadAllText("match.txt")!=code||!(await audio.Task).SequenceEqual(new byte[]{3,0,0,187,128,1,2}))throw new Exception("pair mismatch");
if(link.ModeBits!=4124)throw new Exception("capability packet mismatch");
cts.Cancel();
Console.WriteLine("PASS Camero Java to .NET pairing, camera modes, control, audio, ping");
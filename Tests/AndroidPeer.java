package ua.camero.studio;
import java.net.*;
import java.nio.file.*;
import java.nio.charset.StandardCharsets;
public class AndroidPeer {
 public static void main(String[] args)throws Exception {
    try(ServerSocket server=new ServerSocket(18766,1,InetAddress.getByName("127.0.0.1"));Socket socket=server.accept()){
        Wire w=new Wire(socket);
        Files.write(Paths.get("match.txt"),w.pair().getBytes(StandardCharsets.UTF_8));
        w.confirm();
        w.send(new byte[]{12,'4','1','2','4'});
        byte[] command=w.read();
        if(command[0]!=4||command[1]!=42)throw new AssertionError();
        w.send(new byte[]{3,0,0,(byte)187,(byte)128,1,2});
        byte[] ping=w.read();if(ping[0]!=5)throw new AssertionError();w.send(ping);
        Thread.sleep(800);
    }
 }
}
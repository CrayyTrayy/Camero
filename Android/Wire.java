package ua.camero.studio;
import java.io.*;
import java.net.*;
import java.security.*;
import java.security.interfaces.ECPublicKey;
import java.security.spec.*;
import java.math.BigInteger;
import java.util.*;
import java.nio.*;
import javax.crypto.*;
import javax.crypto.spec.*;
import static java.nio.charset.StandardCharsets.UTF_8;

final class Wire {
 final DataInputStream in;
 final DataOutputStream out;
 final Socket socket;
 byte[] tx,rx,master,peer;
 long sent,received;
 Wire(Socket s)throws Exception{
    socket=s;s.setTcpNoDelay(true);s.setSoTimeout(6000);
    in=new DataInputStream(s.getInputStream());out=new DataOutputStream(s.getOutputStream());
 }
 static byte[] join(byte[]... parts){
    int n=0;for(byte[] b:parts)n+=b.length;
    ByteBuffer result=ByteBuffer.allocate(n);for(byte[] b:parts)result.put(b);return result.array();
 }
 static byte[] mac(byte[] key,byte[] data)throws Exception{
    Mac m=Mac.getInstance("HmacSHA256");m.init(new SecretKeySpec(key,"HmacSHA256"));return m.doFinal(data);
 }
 static byte[] derive(byte[] secret,byte[] salt,String info)throws Exception{
    return mac(mac(salt,secret),join(info.getBytes(UTF_8),new byte[]{1}));
 }
 byte[] take(int n)throws IOException{byte[] b=new byte[n];in.readFully(b);return b;}
 static byte[] coord(BigInteger v){
    byte[] x=v.toByteArray(),y=new byte[32];int len=Math.min(32,x.length);
    System.arraycopy(x,x.length-len,y,32-len,len);return y;
 }
 String pair()throws Exception{
    if(!Arrays.equals(take(4),"CMU2".getBytes(UTF_8)))throw new IOException();
    byte[] pc=take(65);if(pc[0]!=4)throw new IOException();
    KeyPairGenerator g=KeyPairGenerator.getInstance("EC");g.initialize(new ECGenParameterSpec("secp256r1"));
    KeyPair kp=g.generateKeyPair();ECPublicKey pub=(ECPublicKey)kp.getPublic();
    ECPoint point=new ECPoint(new BigInteger(1,Arrays.copyOfRange(pc,1,33)),new BigInteger(1,Arrays.copyOfRange(pc,33,65)));
    PublicKey remote=KeyFactory.getInstance("EC").generatePublic(new ECPublicKeySpec(point,pub.getParams()));
    KeyAgreement ka=KeyAgreement.getInstance("ECDH");ka.init(kp.getPrivate());ka.doPhase(remote,true);
    byte[] local=join(new byte[]{4},coord(pub.getW().getAffineX()),coord(pub.getW().getAffineY()));
    master=derive(ka.generateSecret(),MessageDigest.getInstance("SHA-256").digest(join(pc,local)),"Camero2-USB");
    peer=pc.clone();out.write(local);
    byte[] check=mac(master,"Camero2-match".getBytes(UTF_8));
    return String.format(Locale.ROOT,"%06d",(ByteBuffer.wrap(check).getInt()&0xffffffffL)%1000000);
 }
 void confirm()throws Exception{
    byte[] random=new byte[32];new SecureRandom().nextBytes(random);
    byte[] salt=join(take(32),random);out.write(random);
    tx=derive(master,salt,"Camero1-iOS");rx=derive(master,salt,"Camero1-PC");
    if(!Arrays.equals(read(),new byte[]{10}))throw new IOException();
    socket.setSoTimeout(16000);socket.setKeepAlive(true);send(new byte[]{11});
 }
 static byte[] crypt(int mode,byte[] key,long seq,byte[] input)throws Exception{
    Cipher c=Cipher.getInstance("AES/GCM/NoPadding");
    c.init(mode,new SecretKeySpec(key,"AES"),new GCMParameterSpec(128,ByteBuffer.allocate(12).putInt(0).putLong(seq).array()));
    return c.doFinal(input);
 }
 synchronized void send(byte[] b)throws Exception{
    byte[] data=crypt(Cipher.ENCRYPT_MODE,tx,sent++,b);out.writeInt(data.length);out.write(data);
 }
 byte[] read()throws Exception{
    int size=in.readInt();if(size<17||size>8192)throw new IOException();
    return crypt(Cipher.DECRYPT_MODE,rx,received++,take(size));
 }
}
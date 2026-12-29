package ua.camero.studio;
import android.content.*;
import android.database.*;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import android.provider.OpenableColumns;
import java.io.*;
public final class UpdateFile extends ContentProvider {
 static final Uri URI=Uri.parse("content://ua.camero.studio.update/Camero.apk");
 static final String MIME="application/vnd.android.package-archive";
 static File file(Context c){return new File(c.getCacheDir(),"Camero.apk");}
 public boolean onCreate(){return true;}
 public String getType(Uri uri){return URI.equals(uri)?MIME:null;}
 public ParcelFileDescriptor openFile(Uri uri,String mode)throws FileNotFoundException{
    if(!URI.equals(uri)||!"r".equals(mode))throw new FileNotFoundException();
    return ParcelFileDescriptor.open(file(getContext()),ParcelFileDescriptor.MODE_READ_ONLY);
 }
 public Cursor query(Uri u,String[] p,String w,String[] a,String o){
    if(!URI.equals(u))return null;
    MatrixCursor c=new MatrixCursor(new String[]{OpenableColumns.DISPLAY_NAME,OpenableColumns.SIZE});
    c.addRow(new Object[]{"Camero.apk",file(getContext()).length()});return c;
 }
 public Uri insert(Uri u,ContentValues v){throw new UnsupportedOperationException();}
 public int update(Uri u,ContentValues v,String w,String[] a){throw new UnsupportedOperationException();}
 public int delete(Uri u,String w,String[] a){throw new UnsupportedOperationException();}
}

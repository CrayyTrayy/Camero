namespace Camero;
sealed class DeferredWrite:IDisposable {
    readonly object gate=new();
    readonly System.Threading.Timer timer;
    Action? pending;
    bool disposed;
    public DeferredWrite()=>timer=new(_=>Flush(),null,-1,-1);
    public void Schedule(Action write){
        lock(gate){
            if(disposed)return;
            pending=write;
            timer.Change(250,-1);
        }
    }
    void Flush(){
        lock(gate){var save=pending;pending=null;save?.Invoke();}
    }
    public void Dispose(){
        lock(gate){disposed=true;timer.Dispose();Flush();}
    }
}

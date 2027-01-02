"""Reads and writes the packed files of the 3D body (assets/body_viewer/pack.js)."""
import gzip,json,numpy as np
def unpack(b):
    d=gzip.decompress(b); e=d.index(10); head=json.loads(d[:e]); e+=1; out=[]
    for fmt,n in head:
        st=sum(2 if c=='H' else 1 for c in fmt); rec=np.zeros((n,st),np.uint8); at=0
        for c in fmt:
            if c=='H':
                z=np.frombuffer(d,np.uint8,n,e).astype(np.uint32)|np.frombuffer(d,np.uint8,n,e+n).astype(np.uint32)<<8
                dv=(z>>1)^(-(z&1).astype(np.int64)&0xffff); v=np.cumsum(dv.astype(np.int64))&0xffff; rec[:,at]=v&255; rec[:,at+1]=v>>8; e+=2*n; at+=2
            else:
                v=np.cumsum(np.frombuffer(d,np.uint8,n,e).astype(np.int64))&255; rec[:,at]=v; e+=n; at+=1
        out.append(rec.tobytes())
    return b''.join(out),head
def pack(head,b):
    """the other way round; head = [[fmt,n],...]"""
    out=[json.dumps(head,separators=(',',':')).encode()+b'\n']; o=0
    for fmt,n in head:
        st=sum(2 if c=='H' else 1 for c in fmt); rec=np.frombuffer(b,np.uint8,n*st,o).reshape(n,st); o+=n*st; at=0
        for c in fmt:
            if c=='H':
                v=rec[:,at].astype(np.int64)|rec[:,at+1].astype(np.int64)<<8; dv=np.diff(v,prepend=0); dv=((dv+32768)&0xffff)-32768; z=((dv<<1)^(dv>>63))&0xffff
                out.append((z&255).astype(np.uint8).tobytes()); out.append((z>>8).astype(np.uint8).tobytes()); at+=2
            else: v=rec[:,at].astype(np.int64); out.append((np.diff(v,prepend=0)&255).astype(np.uint8).tobytes()); at+=1
    import zlib; c=zlib.compressobj(9,zlib.DEFLATED,31); return c.compress(b''.join(out))+c.flush()
def surf(path,js):
    m=json.load(open(path+js)); b,head=unpack(open(path+js.replace('.json','.bin'),'rb').read()); n=m['nv']; o=0
    p=np.frombuffer(b,np.uint16,n*4,o).reshape(n,4); o+=n*8; nn=np.frombuffer(b,np.int8,n*4,o).reshape(n,4); o+=n*4; bi=np.frombuffer(b,np.uint16,n*4,o).reshape(n,4); o+=n*8; bw=np.frombuffer(b,np.uint8,n*4,o).reshape(n,4); o+=n*4
    extra=None
    if len(b)-o-m['ni']*4>=n*4: extra=np.frombuffer(b,np.int8,n*4,o).reshape(n,4); o+=n*4
    ix=np.frombuffer(b,np.uint32,m['ni'],o).reshape(-1,3); P=p[:,:3]/65535*m['sc']+np.array(m['lo'])
    return dict(P=P,w4=p[:,3],N=nn[:,:3]/127,n4=nn[:,3],bi=bi,bw=bw/255,ix=ix,extra=extra,head=head,meta=m)

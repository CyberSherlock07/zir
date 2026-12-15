# Прототип RTSP-клієнта (та сама логіка, що в Swift): TCP interleaved, H.264 RTP -> NAL
import socket,sys,re,base64,time,collections
host=sys.argv[1]; url='rtsp://%s:554/chn0'%host
s=socket.create_connection((host,554),timeout=5); buf=b''
cseq=0
def req(method,u,extra=''):
    global cseq,buf; cseq+=1
    s.sendall(('%s %s RTSP/1.0\r\nCSeq: %d\r\nUser-Agent: VX640\r\n%s\r\n'%(method,u,cseq,extra)).encode())
    while True:
        # skip interleaved data that may precede response
        while buf[:1]==b'$' and len(buf)>=4:
            n=int.from_bytes(buf[2:4],'big')
            if len(buf)<4+n: break
            buf=buf[4+n:]
        i=buf.find(b'\r\n\r\n')
        if i>=0 and buf[:1]!=b'$':
            head=buf[:i].decode('latin1'); m=re.search(r'(?i)content-length:\s*(\d+)',head); n=int(m.group(1)) if m else 0
            if len(buf)>=i+4+n:
                body=buf[i+4:i+4+n]; buf=buf[i+4+n:]; return head,body
        buf+=s.recv(65536)
h,b=req('OPTIONS',url); print(h,'\n')
h,b=req('DESCRIBE',url,'Accept: application/sdp\r\n'); print(h); sdp=b.decode('latin1'); print(sdp)
base=re.search(r'(?i)content-base:\s*(\S+)',h); base=base.group(1) if base else url+'/'
ctl=None; invideo=False
for line in sdp.splitlines():
    if line.startswith('m='): invideo=line.startswith('m=video')
    if invideo and line.startswith('a=control:'): ctl=line[10:].strip()
track=ctl if ctl and ctl.startswith('rtsp://') else (base.rstrip('/')+'/'+ctl if ctl and ctl!='*' else url)
print('TRACK',track)
sp=re.search(r'sprop-parameter-sets=([^;\s]+)',sdp)
if sp: print('SPROP',[base64.b64decode(x).hex()[:40] for x in sp.group(1).split(',')])
h,b=req('SETUP',track,'Transport: RTP/AVP/TCP;unicast;interleaved=0-1\r\n'); print(h,'\n')
sess=re.search(r'(?i)session:\s*([^;\r\n]+)',h).group(1).strip()
h,b=req('PLAY',url,'Session: %s\r\nRange: npt=0.000-\r\n'%sess); print(h,'\n')
types=collections.Counter(); frames=0; fu=b''; t0=time.time(); chans=collections.Counter(); pts=collections.Counter(); sizes=[]; lost=0; lastseq=None; first=[]
while time.time()-t0<4:
    while True:
        if len(buf)>=4 and buf[:1]==b'$':
            n=int.from_bytes(buf[2:4],'big')
            if len(buf)<4+n: break
            ch=buf[1]; pkt=buf[4:4+n]; buf=buf[4+n:]; chans[ch]+=1
            if ch!=0 or len(pkt)<12: continue
            cc=pkt[0]&15; x=pkt[0]&16; pad=pkt[0]&32; mark=pkt[1]>>7; pt=pkt[1]&127; seq=int.from_bytes(pkt[2:4],'big'); pts[pt]+=1
            if lastseq is not None and seq!=(lastseq+1)&0xffff: lost+=1
            lastseq=seq
            o=12+4*cc
            if x: o+=4+4*int.from_bytes(pkt[o+2:o+4],'big')
            pl=pkt[o:len(pkt)-(pkt[-1] if pad else 0)]
            t=pl[0]&31; nals=[]
            if 1<=t<=23: nals=[pl]
            elif t==24:
                q=1
                while q+2<=len(pl):
                    l=int.from_bytes(pl[q:q+2],'big'); nals.append(pl[q+2:q+2+l]); q+=2+l
            elif t==28:
                if pl[1]&0x80: fu=bytes([(pl[0]&0xe0)|(pl[1]&31)])+pl[2:]
                else: fu+=pl[2:]
                if pl[1]&0x40: nals=[fu]; fu=b''
            else: types['other%d'%t]+=1
            for nl in nals:
                types[nl[0]&31]+=1; sizes.append(len(nl))
                if len(first)<12: first.append((nl[0]&31,len(nl),mark))
            if mark: frames+=1
        elif buf and buf[:1]!=b'$':
            i=buf.find(b'$'); print('non-interleaved bytes',buf[:60]); buf=buf[i:] if i>0 else b''
        else: break
    buf+=s.recv(65536)
print('chan',dict(chans),'pt',dict(pts),'naltypes',dict(types),'frames(marker)',frames,'lost',lost,'maxnal',max(sizes))
print('first',first)
req('TEARDOWN',url,'Session: %s\r\n'%sess); s.close()

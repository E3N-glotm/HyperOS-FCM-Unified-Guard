#!/usr/bin/env python3
"""Run inside disposable network namespace; no host network or DNS mutation."""
import socket, subprocess, sys, threading, struct
ip="192.0.2.53"
udp=socket.socket(socket.AF_INET,socket.SOCK_DGRAM)
tcp=socket.socket(socket.AF_INET,socket.SOCK_STREAM)
udp.bind((ip,53));tcp.bind((ip,53));tcp.listen(1)
udp.settimeout(5);tcp.settimeout(5)
error=[]
def read_exact(s,n):
    b=b""
    while len(b)<n:
        x=s.recv(n-len(b))
        if not x:raise EOFError()
        b+=x
    return b
def server():
    try:
        q,src=udp.recvfrom(4096)
        assert q[-4:]==b"\x00\x01\x00\x01"
        udp.sendto(q[:2]+b"\x83\x80"+q[4:],src)
        with tcp.accept()[0] as c:
            c.settimeout(5)
            m=read_exact(c,struct.unpack("!H",read_exact(c,2))[0])
            assert m==q
            ans=m[:2]+b"\x81\x80\x00\x01\x00\x01\x00\x00\x00\x00"+m[12:]+b"\xc0\x0c\x00\x01\x00\x01\x00\x00\x00\x3c\x00\x04"+bytes([142,250,99,188])
            c.sendall(struct.pack("!H",len(ans))+ans)
    except BaseException as e:error.append(e)
t=threading.Thread(target=server);t.start()
try:subprocess.run([sys.argv[1]],check=True,timeout=8)
finally:
    t.join(6);udp.close();tcp.close()
assert not error,error

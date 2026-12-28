"""Takes the index out of an .mkv, as some are found: python3 noindex.py film.mkv out.mkv [x: also its entry in the table of contents]"""
import sys
b=bytearray(open(sys.argv[1],'rb').read()); i=b.rfind(bytes.fromhex('1C53BB6B')); assert i>len(b)/2,i
# the index becomes padding of the same size: EC + size field one byte... keep the total length
fb=b[i+4]; n=1
while not fb&(0x80>>(n-1)): n+=1
size=int.from_bytes(b[i+4:i+4+n],'big')&((1<<(7*n))-1); total=4+n+size
b[i]=0xEC; b[i+1:i+9]=(0x0100000000000000|(total-9)).to_bytes(8,'big')
if len(sys.argv)>3: # also take its place out of the table of contents
    j=b.find(bytes.fromhex('53AB841C53BB6B')); assert 0<j<5000; b[j+3:j+7]=bytes.fromhex('1254C367')
open(sys.argv[2],'wb').write(b); print('index of',size,'bytes gone')

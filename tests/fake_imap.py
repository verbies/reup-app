# Tiny IMAP server for the simulator test. Logs every command so we can prove the app only reads.
import socketserver,re,sys,time
def mail(sub,body):return (f"From: Depop <no-reply@depop.com>\r\nSubject: {sub}\r\nDate: {time.strftime('%a, %d %b %Y %H:%M:%S +0000',time.gmtime())}\r\nContent-Type: text/html; charset=utf-8\r\n\r\n<html><body>{body}</body></html>\r\n").encode()
OLD={1:mail('You sold an item','<p>Old sale already handled</p><p>$5.00</p>'),2:mail('Picks for you','<p>Trending now</p>')}
NEW={3:mail('You sold an item 🎉','<p>7mm cuban bracelet stainless</p><p>$12.00</p><p>Buyer: @sample_kai</p>'),4:mail('You have a new offer','<p>@sample_rue sent you an offer of $15.00</p><p>Purple motherboard cyber y2k necklace</p><p>Listed price $20.00</p>')}
logins=0
class H(socketserver.StreamRequestHandler):
    def handle(s):
        global logins
        w=lambda x:s.wfile.write(x.encode() if isinstance(x,str) else x)
        w('* OK ready\r\n')
        for l in s.rfile:
            l=l.decode().strip();t,_,c=l.partition(' ');print(c,flush=True);u=c.upper()
            box=dict(OLD)
            if logins>1:box.update(NEW)
            if u.startswith('LOGIN'):
                if c!='LOGIN "test@example.com" "pa\\"ss"':w(f'{t} NO bad\r\n');continue
                logins+=1
            elif u.startswith('EXAMINE'):w(f'* {len(box)} EXISTS\r\n* OK [UIDVALIDITY 77] ok\r\n* OK [UIDNEXT {max(box)+1}] next\r\n')
            elif u.startswith('UID SEARCH'):
                m=re.search(r'UID (\d+):\*',c);lo=int(m[1]) if m else 1;h=[i for i in box if i>=lo] or [max(box)];w('* SEARCH '+' '.join(map(str,h))+'\r\n')
            elif u.startswith('UID FETCH'):
                i=int(c.split()[2]);b=box[i];w(f'* {i} FETCH (UID {i} BODY[]<0> {{{len(b)}}}\r\n');w(b);w(')\r\n')
            w(f'{t} OK done\r\n')
class S(socketserver.ThreadingTCPServer):allow_reuse_address=True;daemon_threads=True
S(('127.0.0.1',3143),H).serve_forever()

# Tiny IMAP server for the simulator test. Logs every command with a time, so we can prove the app only reads and see how fast it reacts.
# "GET /deliver" makes a new Depop email arrive.
import socketserver,re,time,select,threading
def mail(sub,body):return (f"From: Depop <no-reply@depop.com>\r\nSubject: {sub}\r\nDate: {time.strftime('%a, %d %b %Y %H:%M:%S +0000',time.gmtime())}\r\nContent-Type: text/html; charset=utf-8\r\n\r\n<html><body>{body}</body></html>\r\n").encode()
box={1:mail('You sold an item','<p>Old sale already handled</p><p>$5.00</p>'),2:mail('Picks for you','<p>Trending now</p>')}
SALE=''.join(f'<p>{x}</p>' for x in ['You’ve made a sale!','Make sure to drop it off before Wed, Jan 6. The faster you ship, the faster you get paid.','Find a drop-off location','Download shipping label','Sale details','Y2K Dickies dark gray double knee relaxed straight leg…','Size: 32"','$17.00','Ship to','Sample Person','1 Main St','Nashville','TN 37221','US','Buyer info','j','kai','100M+ items have been given a second life by Depop users since we were founded.','Payment details','Item price','$17.00','Payment processing fee (?',')','–$0.73','Buyer paid for shipping','What you’ll receive','$16.27','Your payments will be automatically transferred to your Depop balance.'])
NEW=[mail('You sold an item','<p>Bought by claude</p><p>White waffle long sleeve M</p><p>$24.00</p>'),mail('You sold 2 items','<p>Sold to @claude</p><p>Distressed fingerless gloves grey</p><p>$15.00</p><p>Baggy carpenter jeans 32x30</p><p><s>$60.00</s></p><p>$45.00</p>'),mail('You have a new offer','<p>@claude sent you an offer</p><p>Purple motherboard cyber y2k necklace</p><p><s>$25.00</s> $20.00</p><p>Offer price</p><p>$16.00</p>'),mail('You have a new offer','<p>Hi verb,</p><p>@claude has sent you an offer</p><p>$19.00</p><p>You have 24 hours to accept, counter or decline.</p><p>Thanks,</p><p>Team Depop</p>'),mail('You’ve made a sale on Depop! Here’s your USPS label',SALE)]
T0=time.time()
def log(*a):print(f'{time.time()-T0:8.2f}',*a,flush=True)
class H(socketserver.StreamRequestHandler):
    rbufsize=0
    def w(s,x):s.wfile.write(x.encode() if isinstance(x,str) else x)
    def handle(s):
        try:s.go()
        except OSError:pass
    def go(s):
        # A web request talks first, a mail app waits for the greeting.
        if select.select([s.connection],[],[],.25)[0]:
            q=s.rfile.readline().decode().split()[1]
            if q=='/deliver' and NEW:box[max(box)+1]=NEW.pop(0);log('--- EMAIL ARRIVED')
            elif q=='/sample':
                b=open('tests/push-start.json').read();s.w('HTTP/1.1 200 OK\r\nContent-Length: %d\r\nConnection: close\r\n\r\n'%len(b.encode())+b);return
            elif q!='/deliver':log('=== '+q[1:].replace('-',' '))
            s.w('HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok');return
        s.w('* OK ready\r\n')
        for l in iter(s.rfile.readline,b''):
            l=l.decode().strip();t,_,c=l.partition(' ');log(re.sub('LOGIN.*','LOGIN',c));u=c.upper()
            if u.startswith('LOGIN'):
                if c!='LOGIN "test@example.com" "pa\\"ss"':s.w(f'{t} NO bad\r\n');continue
            elif u=='CAPABILITY':s.w('* CAPABILITY IMAP4rev1 IDLE\r\n')
            elif u.startswith('EXAMINE'):s.w(f'* {len(box)} EXISTS\r\n* OK [UIDVALIDITY 77] ok\r\n* OK [UIDNEXT {max(box)+1}] next\r\n')
            elif u=='IDLE':
                n=len(box);s.w('+ idling\r\n')
                while True:
                    if select.select([s.connection],[],[],.1)[0]:
                        if not s.rfile.readline():return
                        break
                    if len(box)>n:n=len(box);s.w(f'* {n} EXISTS\r\n')
            elif u.startswith('UID SEARCH'):
                m=re.search(r'UID (\d+):\*',c[4:]);lo=int(m[1]) if m else 1;h=[i for i in box if i>=lo] or [max(box)];s.w('* SEARCH '+' '.join(map(str,h))+'\r\n')
            elif u.startswith('UID FETCH'):
                for i in map(int,c.split()[2].split(',')):
                    b=box[i];h='HEADER.FIELDS' in u
                    if h:b=b[:b.index(b'\r\n\r\n')+4]
                    s.w(f'* {i} FETCH (UID {i} FLAGS ({"" if i>1 else chr(92)+"Seen"}) BODY[{"HEADER.FIELDS (FROM SUBJECT DATE)" if h else ""}] {{{len(b)}}}\r\n');s.w(b);s.w(')\r\n')
            s.w(f'{t} OK done\r\n')
class S(socketserver.ThreadingTCPServer):allow_reuse_address=True;daemon_threads=True
S(('127.0.0.1',3143),H).serve_forever()

import http.server, json, sys, os
port = int(sys.argv[sys.argv.index('--port')+1]) if '--port' in sys.argv else int(os.environ.get('STUB_PORT','0'))
mode = os.environ.get('STUB_MODE','echo')
logf = os.environ.get('STUB_LOG','/dev/null')
blob = b'hello-model-bytes'*100
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self,*a): pass
    def do_GET(self):
        open(logf,'a').write('GET '+self.path+'\n')
        if self.path=='/health': self.send_response(200); self.end_headers(); self.wfile.write(b'{"status":"ok"}'); return
        if self.path=='/model': self.send_response(200); self.send_header('Content-Length',str(len(blob))); self.end_headers(); self.wfile.write(blob); return
        self.send_response(404); self.end_headers()
    def do_POST(self):
        n=int(self.headers['Content-Length']); body=json.loads(self.rfile.read(n))
        open(logf,'a').write('POST '+self.path+' '+json.dumps(body)+'\n')
        u=body['messages'][1]['content']; t=u[len('<text>\n'):-len('\n</text>')]
        out={'echo':t.replace('teh','the'),'wrapped':'<text>\n'+t+'\n</text>','fence':'```\n'+t+'\n```','quote':'"'+t+'"','empty':'','huge':t*10,'err':''}[mode]
        if mode=='err': self.send_response(200); self.end_headers(); self.wfile.write(b'{"error":"x"}'); return
        self.send_response(200); self.send_header('Content-Type','application/json'); self.end_headers()
        self.wfile.write(json.dumps({'choices':[{'message':{'content':out}}]}).encode())
http.server.ThreadingHTTPServer(('127.0.0.1',port),H).serve_forever()

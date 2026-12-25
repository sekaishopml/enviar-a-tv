"""Páginas con anuncios trampa, un servidor de video y una TV Samsung de mentira para probar la app en el simulador."""
import json
import os
import re
import threading
import urllib.request
from html import unescape
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MOVIE = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'video.mp4'), 'rb').read()
log = {'anuncios': [], 'ordenes': [], 'direcciones': [], 'recibidos': 0, 'intacto': False, 'volumen': 20}
tv = {'estado': 'STOPPED', 'posicion': 0}

HOME = '''<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width"><title>Episodio 1 | Prueba</title>
<body style="font:18px sans-serif"><h1>Episodio 1</h1><iframe src="http://127.0.0.1:8080/%s" allowfullscreen style="width:100%%;height:240px;border:0"></iframe>
<script>document.addEventListener('click',()=>window.open('http://127.0.0.1:8080/anuncio?de=pagina'))</script>'''
# Cada toque intenta abrir una ventana y llevarse la página entera a otro sitio.
PLAYER = '''<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width"><body style="margin:0;background:#123">
<video playsinline style="width:100%%;height:180px"></video><button style="font-size:22px;padding:12px" onclick="play()">Reproducir</button>
<script>function play(){window.open('http://127.0.0.1:8080/anuncio?de=ventana');try{top.location='http://127.0.0.1:8080/anuncio?de=salto'}catch(e){}
const v=document.querySelector('video');v.src='%s';v.play().catch(()=>0)}</script>'''


class Web(BaseHTTPRequestHandler):
    def log_message(self, *args): pass

    def out(self, code, body=b'', kind='text/html', **extra):
        body = body.encode() if isinstance(body, str) else body
        self.send_response(code)
        self.send_header('Content-Type', kind)
        self.send_header('Content-Length', str(len(body)))
        for k, v in extra.items(): self.send_header(k.replace('_', '-'), v)
        self.end_headers()
        try: self.wfile.write(body)
        except OSError: pass

    def do_GET(self):
        path = self.path.split('?')[0]
        if path == '/': return self.out(200, HOME % 'reproductor')
        if path == '/negado': return self.out(200, HOME % 'reproductor-negado')
        if path == '/reproductor': return self.out(200, PLAYER % '/video.mp4?clave=a&b=2')
        if path == '/reproductor-negado': return self.out(200, PLAYER % '/privado.mp4')
        if path == '/anuncio': log['anuncios'].append(self.path); return self.out(200, '<h1>ANUNCIO</h1>')
        if path == '/estado': return self.out(200, json.dumps(log), 'application/json')
        if path == '/privado.mp4' and 'Referer' not in self.headers: return self.out(403)
        if path not in ('/video.mp4', '/privado.mp4'): return self.out(404)
        m = re.match(r'bytes=(\d+)-(\d*)', self.headers.get('Range', ''))
        if not m: return self.out(200, MOVIE, 'application/octet-stream', Accept_Ranges='bytes')
        a = int(m[1]); z = min(int(m[2] or len(MOVIE) - 1), len(MOVIE) - 1)
        self.out(206, MOVIE[a:z + 1], 'video/mp4', Content_Range='bytes %d-%d/%d' % (a, z, len(MOVIE)))


class Television(Web):
    def do_GET(self):
        if self.path != '/dmr': return self.out(404)
        service = '<service><serviceType>urn:schemas-upnp-org:service:%s:1</serviceType><controlURL>/upnp/control/%s1</controlURL></service>'
        self.out(200, '<root><device><friendlyName>[TV] Prueba</friendlyName><serviceList>' + service % (('RenderingControl',) * 2) + service % (('AVTransport',) * 2) + '</serviceList></device></root>', 'text/xml')

    def do_POST(self):
        body = self.rfile.read(int(self.headers['Content-Length'])).decode()
        action = self.headers['SOAPAction'].strip('"').split('#')[1]
        if not action.startswith('Get'): log['ordenes'].append(action)
        reply = '<ok/>'
        if action == 'SetAVTransportURI':
            url = unescape(re.search('<CurrentURI>(.*?)</CurrentURI>', body)[1])
            log['direcciones'].append(url)
            # Como la Samsung real con https: no puede abrir el enlace original.
            if ':8080/' in url: return self.out(500, '<errorCode>716</errorCode><errorDescription>Resource not found</errorDescription>')
            data = urllib.request.urlopen(url, timeout=20).read()
            log['recibidos'], log['intacto'] = len(data), data == MOVIE
        elif action == 'Play': tv['estado'] = 'PLAYING'
        elif action == 'Pause': tv['estado'] = 'PAUSED_PLAYBACK'
        elif action == 'Stop': tv['estado'] = 'STOPPED'
        elif action == 'GetTransportInfo': reply = '<CurrentTransportState>%s</CurrentTransportState>' % tv['estado']
        elif action == 'GetPositionInfo':
            tv['posicion'] += 2
            reply = '<TrackDuration>0:23:08</TrackDuration><RelTime>0:%02d:%02d</RelTime>' % divmod(tv['posicion'], 60)
        elif action == 'GetVolume': reply = '<CurrentVolume>%d</CurrentVolume>' % log['volumen']
        elif action == 'SetVolume': log['volumen'] = int(re.search('<DesiredVolume>(\\d+)', body)[1])
        self.out(200, reply, 'text/xml')


threading.Thread(target=ThreadingHTTPServer(('', 9197), Television).serve_forever, daemon=True).start()
ThreadingHTTPServer(('', 8080), Web).serve_forever()

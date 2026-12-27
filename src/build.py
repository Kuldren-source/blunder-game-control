# Builds Panel/panel.html from the pieces in this folder. Run: python src/build.py
import os, re
here = os.path.dirname(os.path.abspath(__file__)); read = lambda f: open(os.path.join(here, f), encoding='utf-8').read()
qr = read('qrcode.js'); qr = qr[:qr.index('// multibyte support')] if '// multibyte support' in qr else qr
qr = ''.join(c if ord(c) < 128 else ' ' for c in qr)
h = read('ui.html').replace('/*SCHEMA*/', read('schema.json').replace('</', '<\\/')).replace('/*PARSE*/', read('cfgparse.js'))
h = h.replace('/*QR*/', '// QR code generator, (c) 2009 Kazuhiko Arase, MIT license\n' + qr)
assert all(ord(c) < 128 for c in h)
open(os.path.join(here, '..', 'Panel', 'panel.html'), 'w', encoding='ascii', newline='\n').write(h)

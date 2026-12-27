"""APK_SIGN_KEY secret থেকে চাবির ফাইল বানায়। চাবি বা পাসওয়ার্ড কখনো ছাপে না, ভুল হলে শুধু গঠন জানায়।"""
import base64, os, re, subprocess, sys
raw = os.environ.get('KEY', '')
out = os.path.join(os.environ['RUNNER_TEMP'], 'k.p12')
def warn(m): print(f'::warning::{m}। APK সাইন ছাড়া তৈরি হবে'); sys.exit(0)
if not raw.strip(): warn('APK_SIGN_KEY নেই')
s = re.sub(r'[\s\ufeff\u200b"\'`]', '', raw)
s = re.sub(r'^(export)?APK_SIGN_KEY[=:]', '', s)
pw, sep, b = s.partition(':')
good = re.sub(r'[^A-Za-z0-9+/=]', '', b)
try: data = base64.b64decode(good + '=' * (-len(good.rstrip('=')) % 4) if not good.endswith('=') else good)
except Exception: data = b''
if not sep or data[:1] != b'\x30' or len(data) < 1000:
    warn(f'চাবির গঠন মেলেনি: মোট {len(raw)} অক্ষর, লাইন {len(raw.splitlines())}, কোলন {s.count(":")}, কোলনের আগে {len(pw)}, পরে {len(b)}, অচেনা অক্ষর {len(b) - len(good)}, ফাইল {len(data)} বাইট, "-----" {"আছে" if "-----" in raw else "নেই"}')
print(f'::add-mask::{pw}')
open(out, 'wb').write(data)
r = subprocess.run(['keytool', '-list', '-keystore', out, '-storetype', 'PKCS12', '-storepass:env', 'P', '-alias', 'app'], env={**os.environ, 'P': pw}, capture_output=True)
if r.returncode: warn('চাবির পাসওয়ার্ড বা নাম মেলেনি')
with open(os.environ['GITHUB_ENV'], 'a') as f: f.write(f'SIGN_FILE={out}\nSIGN_PASS={pw}\nSIGNED=1\n')
print('চাবি ঠিক আছে')

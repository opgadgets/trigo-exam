"""এমুলেটরে আসল APK বসিয়ে ব্যবহারকারীর মতো চালিয়ে দেখে। ভুল পেলে বিল্ড থামে, ছবি shots/ ফোল্ডারে থাকে।"""
import json, pathlib, re, subprocess, sys, time, unicodedata
import xml.etree.ElementTree as ET

ROOT = pathlib.Path(__file__).resolve().parents[2]
PKG = re.search(r'^appId=(.+)$', (ROOT / 'android/app.properties').read_text('utf-8'), re.M)[1].strip()
SHOTS = ROOT / 'shots'; SHOTS.mkdir(exist_ok=True)
nfc = lambda s: unicodedata.normalize('NFC', s or '')
def adb(*a, raw=False):
    r = subprocess.run(['adb', *a], capture_output=True, timeout=120)
    return r.stdout if raw else r.stdout.decode('utf-8', 'replace') + r.stderr.decode('utf-8', 'replace')
def sh(c): return adb('shell', c)
def shot(n): (SHOTS / f'{n}.png').write_bytes(adb('exec-out', 'screencap', '-p', raw=True))
def nodes():
    sh('uiautomator dump /sdcard/ui.xml')
    try: root = ET.fromstring(adb('exec-out', 'cat', '/sdcard/ui.xml', raw=True))
    except ET.ParseError: return []
    ns = [('|'.join(nfc(n.get(k)) for k in ('text', 'content-desc', 'resource-id')), list(map(int, re.findall(r'\d+', n.get('bounds')))), n.get('package')) for n in root.iter('node')]
    # এমুলেটরের নিজের অ্যাপ (যেমন Pixel Launcher) হ্যাং করলে তার মেসেজ সরিয়ে আবার দেখা হয়
    for t, (a, b, c, d), _ in ns:
        if 'aerr_wait' in t: sh(f'input tap {(a + c) // 2} {(b + d) // 2}'); time.sleep(3); return []
    return ns
def find(t, nth=0, wait=25):
    t, end = nfc(t), time.time() + wait
    while True:
        ns = nodes(); hit = [n for n in ns if re.search(t, n[0])]
        if len(hit) > max(nth, 0): return hit[nth][1]
        if time.time() > end:
            shot('FAIL'); print('স্ক্রিনে ছিল:', [n[0] for n in ns if n[0].strip('|')]); sys.exit(f'পাওয়া যায়নি: {t}')
        time.sleep(1)
def tap(t, nth=0):
    a, b, c, d = find(t, nth); sh(f'input tap {(a + c) // 2} {(b + d) // 2}'); time.sleep(1.2)
def scroll_tap(t, nth=0):
    # পর্দার বাইরের জিনিসও তালিকায় আসে (মাপ ০), তাই মাঝামাঝি না আসা পর্যন্ত আগে নিচে, পরে ওপরে স্ক্রল করা হয়
    for i in range(20):
        a, b, c, d = find(t, nth)
        if 400 < b and d < 2100 and d - b > 40: return tap(t, nth)
        sh('input swipe 540 1500 540 900 400' if i < 8 else 'input swipe 540 900 540 1500 400'); time.sleep(.8)
    shot('FAIL'); sys.exit(f'স্ক্রল করেও পাওয়া যায়নি: {t}')
def launch(): sh(f'monkey -p {PKG} -c android.intent.category.LAUNCHER 1'); time.sleep(4)
def front(): return PKG in ''.join(l for l in sh('dumpsys activity activities').splitlines() if 'ResumedActivity' in l)
def ok(c, m):
    print(('ঠিক আছে: ' if c else 'ভুল: ') + m, flush=True)
    if not c: shot('FAIL'); sys.exit(1)

print(adb('install', '-r', sys.argv[1]))
sh('settings put system screen_off_timeout 1800000'); sh('settings put global hide_error_dialogs 1'); time.sleep(10)
sh('cmd alarm set-timezone Asia/Dhaka'); shot('0-home'); launch()
find('প্র্যাকটিস'); shot('1-home'); ok(True, 'অ্যাপ খোলে')

# ---------- এই অ্যাপের নিজের পরীক্ষা ----------
if any(nfc('প্র্যাকটিস শুরু করি') in n[0] for n in nodes()): ok(any(nfc('আইডি') in n[0] for n in nodes()), 'সার্ভার সাড়া দেয়, লগইন পাতা আসে'); scroll_tap('প্র্যাকটিস শুরু করি')
find('গতি'); tap(r'^৫টি প্রশ্ন'); find('১/৫'); shot('2-question')
sh('input keyevent 4'); find('চালিয়ে যাই'); tap('চালিয়ে যাই'); find('১/৫'); ok(front(), 'পেছনের বাটনে প্র্যাকটিস হারায় না')
for i in range(5): scroll_tap('পরের প্রশ্ন|ব্যাখ্যা দেখি')
find('সঠিক উত্তর'); shot('3-explain'); ok(True, 'শেষে উত্তর ও ব্যাখ্যা দেখায়')
sh('input keyevent 4'); find(r'১০টি প্রশ্ন'); ok(front(), 'পেছনের বাটনে তালিকায় ফেরে')
sh('svc wifi disable'); sh('svc data disable'); time.sleep(2); sh(f'am force-stop {PKG}'); launch(); find('প্র্যাকটিস'); shot('4-offline'); ok(True, 'নেট ছাড়া খোলে')
ok('FATAL EXCEPTION' not in adb('logcat', '-d', '-s', 'AndroidRuntime'), 'কোনো ক্র্যাশ নেই')
print('সব পরীক্ষা পাস')

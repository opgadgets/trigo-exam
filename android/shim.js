// APK-র ভেতরে ওয়েব অ্যাপের আগে চলে। ওয়েবসাইটে এই ফাইল লাগে না।
(() => {
  const A = window.AndroidApp;
  window.Native = {
    elapsed: () => A.elapsed(),            // ফোন চালুর পর কত সময়, ঘড়ি বদলালেও বদলায় না
    boot: () => A.boot(),                  // ফোন রিস্টার্ট হলে বদলায়
    secure: on => A.secure(!!on),          // পরীক্ষার সময় স্ক্রিনশট বন্ধ
    speak: t => A.speak(t),
    save: (name, b64) => A.save(name, 'application/pdf', b64)
  };
  // পেছনের বাটন
  window.androidBack = () => {
    const d = document.querySelector('dialog[open]');
    if (d) { d.close(); d.remove(); return true; }
    const cam = document.querySelector('#cam [data-a=camx]');
    if (cam) { cam.click(); return true; }
    if (document.querySelector('#exam')) {
      const b = document.querySelector('#exam [data-a=leave]');
      if (b) b.click(); else toast('পরীক্ষা চলছে। শেষ না করে বের হওয়া যাবে না।', 1);
      return true;
    }
    for (const s of ['[data-a=pquit]', '[data-a=pback]', '[data-a=mback]', 'main [data-a=ttab][data-v=exams]', 'main [data-a=tab][data-v=live]']) {
      const b = document.querySelector(s);
      if (b) { b.click(); return true; }
    }
    const f = document.querySelector('.nav button');
    if (f && f.getAttribute('aria-pressed') != 'true') { f.click(); return true; }
    return false;
  };
})();

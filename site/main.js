// Language switch + device-matched main button. The page stays readable without this script.
(() => {
  const root = document.documentElement;
  const REL = 'https://github.com/WooHey-P/woohey-mindmap/releases/latest/download/';
  const both = (ko, en) => `<span lang="ko">${ko}</span><span lang="en">${en}</span>`;

  function setLang(lang, save) {
    root.lang = lang;
    root.dataset.lang = lang;
    for (const b of document.querySelectorAll('[data-set]')) b.setAttribute('aria-pressed', String(b.dataset.set === lang));
    for (const img of document.querySelectorAll('img[data-alt-ko]')) img.alt = img.dataset[lang === 'ko' ? 'altKo' : 'altEn'];
    for (const t of document.querySelectorAll('title[data-ko]')) t.textContent = t.dataset[lang];
    if (save) try { localStorage.setItem('lang', lang); } catch {}
  }

  let saved = null;
  try { saved = localStorage.getItem('lang'); } catch {}
  setLang(saved === 'ko' || saved === 'en' ? saved : (navigator.language || '').toLowerCase().startsWith('ko') ? 'ko' : 'en', false);
  for (const b of document.querySelectorAll('[data-set]')) b.addEventListener('click', () => setLang(b.dataset.set, true));

  // Help links (#help-mac): open the folded section they point to.
  function openHelp(id) {
    const d = id && document.getElementById(id);
    if (!(d instanceof HTMLDetailsElement)) return;
    d.open = true;
    d.querySelector('summary').focus();
  }
  // After the default hash jump, which would otherwise move focus back to <body>.
  const later = (id) => setTimeout(() => openHelp(id), 0);
  for (const a of document.querySelectorAll('a[href^="#help-"]')) a.addEventListener('click', () => later(a.hash.slice(1)));
  addEventListener('load', () => later(location.hash.slice(1)));

  // Main button: first matching rule wins (Android → iPhone/iPad → macOS → others).
  const ua = navigator.userAgent;
  const web = 'showOpenFilePicker' in window && 'showDirectoryPicker' in window && 'locks' in navigator;
  const kind = /Android/i.test(ua) ? 'android'
    : /iPhone|iPad|iPod/.test(ua) || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1) ? 'ios'
    : /Macintosh|Mac OS X/.test(ua) ? 'mac'
    : web ? 'web' : 'other';

  // The rest only applies to pages with the device-matched button (home hero, download page).
  if (!document.getElementById('cta-main')) return;
  const warn = document.getElementById('web-warn');
  if (warn) warn.hidden = web;

  const main = document.getElementById('cta-main');
  const webBtn = document.getElementById('cta-web');
  const all = document.getElementById('cta-all') || {};   // only on the home page
  const meta = document.getElementById('cta-meta');
  const tail = both('무료 · 오픈소스(MIT) · v0.2.4', 'Free · Open source (MIT) · v0.2.4 · Korean-only interface');

  // 스토어는 새 창으로: 사이트를 떠나지 않게
  const toStore = (url) => { main.href = url; main.target = '_blank'; main.rel = 'noopener'; };

  switch (kind) {
    case 'android':
      toStore('https://play.google.com/store/apps/details?id=com.woohey.mindmap');
      main.innerHTML = both('Google Play에서 받기', 'Get it on Google Play');
      // 버전은 적지 않는다: Play는 심사 때문에 다른 플랫폼보다 늦을 수 있다
      meta.innerHTML = both('Android 7.0 이상 · 무료 · 오픈소스(MIT)', 'Android 7.0 or later · Free · Open source (MIT) · Korean-only interface');
      all.hidden = false;
      break;
    case 'ios':
      toStore('https://apps.apple.com/app/id6847382387');
      main.innerHTML = both('App Store에서 받기', 'Get it on the App Store');
      // 버전은 적지 않는다: App Store는 심사 때문에 다른 플랫폼보다 늦을 수 있다
      meta.innerHTML = both('iPhone·iPad · 무료 · 오픈소스(MIT)', 'iPhone and iPad · Free · Open source (MIT) · Korean-only interface');
      all.hidden = false;
      break;
    case 'mac':
      main.href = REL + 'woohey-mindmap-macos.dmg';
      main.innerHTML = both('macOS용 다운로드', 'Download for macOS');
      meta.innerHTML = both('macOS 12 이상 · Apple Silicon·Intel · ', 'macOS 12 or later · Apple Silicon and Intel · ') + tail;
      webBtn.hidden = !web;
      all.hidden = false;
      break;
    case 'web':
      main.href = 'app/';
      main.innerHTML = both('브라우저에서 바로 열기', 'Open in your browser');
      meta.innerHTML = both('설치 없이 사용 · ', 'Nothing to install · ') + tail;
      all.hidden = false;
      break;
    case 'other':
      main.innerHTML = both('지원 플랫폼 보기', 'See supported platforms');
      break;
  }
})();

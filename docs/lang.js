(function () {
  var params = new URLSearchParams(window.location.search);
  var urlLang = params.get('lang');
  var saved = null;
  try { saved = localStorage.getItem('spotlight_docs_lang'); } catch (e) {}

  var browserLang = (navigator.language || 'en').toLowerCase();
  var initial = (urlLang === 'zh' || urlLang === 'en')
    ? urlLang
    : (saved === 'zh' || saved === 'en')
      ? saved
      : (browserLang.indexOf('zh') === 0 ? 'zh' : 'en');

  function apply(lang) {
    document.documentElement.setAttribute('data-lang', lang);
    document.documentElement.setAttribute('lang', lang === 'zh' ? 'zh-CN' : 'en');
    var btn = document.getElementById('langToggle');
    if (btn) btn.textContent = lang === 'zh' ? 'English' : '中文';
    try { localStorage.setItem('spotlight_docs_lang', lang); } catch (e) {}
  }

  apply(initial);

  document.addEventListener('DOMContentLoaded', function () {
    apply(document.documentElement.getAttribute('data-lang') || initial);
    var btn = document.getElementById('langToggle');
    if (btn) {
      btn.addEventListener('click', function () {
        var cur = document.documentElement.getAttribute('data-lang') || 'en';
        apply(cur === 'zh' ? 'en' : 'zh');
      });
    }
  });
})();

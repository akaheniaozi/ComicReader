(function (theme) {
  if (location.origin !== 'https://www.bilimanga.net' ||
      location.pathname !== '/search.html' || !document.head || !document.body) return;
  const root = document.documentElement;
  const marker = 'data-reader-search';
  const sheetId = 'reader-search-appearance';
  root.setAttribute(marker, theme);
  if (document.getElementById(sheetId)) return;
  const sheet = document.createElement('style');
  sheet.id = sheetId;
  sheet.textContent = __SEARCH_CSS__;
  document.head.appendChild(sheet);
  const $ = (s, from=document) => from.querySelector(s);
  const initialized = new WeakSet();
  let positioned = false;
  const rememberInteraction = () => { positioned = true; };
  for (const event of ['pointerdown','touchstart','wheel','keydown']) {
    window.addEventListener(event,rememberInteraction,{capture:true,passive:true,once:true});
  }
  function alignFirstPage() {
    if (positioned || location.hash) return;
    const nav = performance.getEntriesByType('navigation')[0];
    if (nav && nav.type === 'back_forward') return;
    // The site header disappears after the app has loaded its CSS. Correct
    // a small automatic shift only on first layout, never after reader input.
    const align = () => {
      if (!positioned && window.scrollY>0 && window.scrollY<140) window.scrollTo(0,0);
    };
    // The app may keep the results offscreen for several seconds before
    // switching to the web view. Wait for the actual viewport movement.
    window.addEventListener('scroll',align,{once:true,passive:true});
    requestAnimationFrame(align);
  }
  function enhanceForm(card) {
    const field = $('#search_code',card);
    const img = $('#search-captcha',card);
    const refresh = $('#refresh-code',card);
    const submit = $('button[type=submit]',card);
    if (!field || !img || !refresh || !submit || initialized.has(img)) return;
    initialized.add(img);
    field.setAttribute('enterkeyhint','search');
    refresh.setAttribute('aria-label','換一張驗證碼');
    const help = document.createElement('p');
    help.className = 'reader-feedback';
    help.setAttribute('role','status');
    help.setAttribute('aria-live','polite');
    submit.before(help);
    let timer, submitTimer;
    const until = performance.now() + Math.min(5500, Number(window.readerSearchDelay) || 0);
    const original = submit.textContent;
    function countdown() {
      const remaining = Math.ceil((until-performance.now())/1000);
      if (remaining > 0) {
        submit.textContent = original + '（' + remaining + ' 秒）';
        submit.setAttribute('aria-disabled','true');
        setTimeout(countdown, 250);
      } else {
        submit.textContent = original;
        submit.removeAttribute('aria-disabled');
      }
    }
    if (until > performance.now()) countdown();
    function settle(broken) {
      clearTimeout(timer);
      refresh.removeAttribute('aria-busy');
      refresh.classList.toggle('reader-broken',broken);
      if (broken) help.textContent = '圖片載入失敗，請點右側按鈕重試。';
      else if (help.dataset.source==='image') help.textContent = '';
    }
    function pending() {
      help.dataset.source = 'image';
      help.textContent = '';
      refresh.classList.remove('reader-broken');
      refresh.setAttribute('aria-busy','true');
      clearTimeout(timer);
      timer = setTimeout(()=>settle(!img.complete || !img.naturalWidth),10000);
    }
    img.addEventListener('load',()=>settle(false));
    img.addEventListener('error',()=>{ help.dataset.source='image'; settle(true); });
    refresh.addEventListener('click',pending,true);
    if (!img.complete) pending();
    else if (!img.naturalWidth) {help.dataset.source='image';settle(true);}
    function reset() {
      clearTimeout(submitTimer);
      submit.removeAttribute('aria-busy');
      if (help.dataset.source==='submit') help.textContent = '';
    }
    field.addEventListener('input',reset);
    field.addEventListener('invalid',()=>{
      reset();
      help.dataset.source='submit';
      help.textContent = '請依圖片輸入驗證碼，再點「驗證並搜尋」。';
    });
    if (field.form) field.form.addEventListener('submit',e=>{
      if (e.defaultPrevented) return;
      if (performance.now() < until) {
        e.preventDefault();
        help.dataset.source='submit';
        help.textContent='請等倒數結束後再送出，已保留你的輸入。';
        return;
      }
      if (submit.getAttribute('aria-busy')==='true') {e.preventDefault(); return;}
      window.readerSearchSent = true;
      submit.setAttribute('aria-busy','true');
      help.dataset.source='submit';
      help.textContent = '';
      submitTimer=setTimeout(()=>{
        reset();
        help.textContent = '等待回應中，請檢查網路連線。';
      },12000);
    });
    window.addEventListener('pageshow',reset);
  }

  function update() {
    const card = $('main form .captcha #search_code');
    if (card && $('main form #refresh-code #search-captcha')) {
      root.dataset.readerView='verify';
      enhanceForm(card.closest('main'));
      return;
    }
    const heading=$('.module-header .module-title .hot');
    const module=heading && heading.closest('.module');
    if (module) {
      module.classList.add('reader-module');
      const title=heading.closest('.module-title').cloneNode(true);
      title.querySelector('.hot').remove();
      const zero=/(?:共有|共|找到)\s*0\s*(?:條|条|部|筆|本)/.test(title.textContent);
      if (zero && !$('.book-li',module)) {
        root.dataset.readerView='empty';
        if (!$('.reader-none',module)) {
          const panel=document.createElement('div');
          panel.className='reader-none';
          panel.setAttribute('role','status');
          const name=document.createElement('strong'), hint=document.createElement('p');
          name.textContent='沒有找到相關漫畫';
          hint.textContent='試試縮短書名，或改用作者名搜尋。';
          panel.append(name,hint);
          module.appendChild(panel);
        }
        return;
      }
    }
    const links = Array.from((module || document).querySelectorAll('a[href*="/detail/"]')).filter(a=>
      a.origin===location.origin && /^\/detail\/\d+\.html$/.test(a.pathname)
       && !a.closest('header,footer,nav,.search-hot-history') &&
       $('img',a) && $('.book-title,figcaption,h4,h3',a));
    if (links.length) {
      if (root.dataset.readerView!=='results') alignFirstPage();
      root.dataset.readerView='results';
      for (const link of links) {
        if (initialized.has(link)) continue;
        initialized.add(link);
        link.classList.add('reader-book');
        const image=$('img',link);
        image.decoding='async';
        const source=image.dataset.src || image.dataset.original;
        if (source) {
          try {
            const url=new URL(source,document.baseURI);
            if (url.protocol==='https:' && !url.username && !url.password) {
              image.loading='lazy';
              if (image.src!==url.href) image.src=url.href;
              image.style.opacity='1';
            }
          } catch (_) {}
        }
        const title=$('.book-title,figcaption,h4,h3',link);
        title.classList.add('reader-title');
        const cover=image.closest('figure,.book-cover-wrap,.book-cover-box') || image;
        if (cover !== link && !cover.contains(title)) cover.classList.add('reader-cover');
        if ((link.classList.contains('book-layout') && $('.book-cell',link) && $('.book-cover',link)) ||
            (link.children.length === 2 && link.firstElementChild.contains(image) &&
            link.lastElementChild.contains(title))) {
          link.classList.add('reader-row');
        }
      }
      return;
    }
    const empty=$('.search-empty,.search-no-result,.no-result,.no-results,.empty-result');
    if (empty) {
      root.dataset.readerView='empty';
      empty.classList.add('reader-empty');
      return;
    }
    if ($('#searchForm') && $('#searchkey') && !$('.error,[role=alert],.search-result,.search-results')) {
      root.dataset.readerView='start';
      return;
    }
    root.removeAttribute('data-reader-view');
  }
  update();
  // Includes asynchronously inserted result cards. Theme changes reuse the same observer.
  let scheduled = false;
  const watch = new MutationObserver(()=>{
    if (scheduled) return;
    scheduled=true;
    requestAnimationFrame(()=>{scheduled=false;update();});
  });
  watch.observe(document.body,{childList:true,subtree:true});
})

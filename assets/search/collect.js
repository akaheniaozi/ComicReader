(function collect() {
  const home = 'https://www.bilimanga.net';
  if (location.origin !== home || location.pathname !== '/search.html') return null;
  const notice = (document.body?.textContent || '').replace(/\s+/g,'');
  if (/兩次搜索的間隔時間不得少[於于][5５]秒|两次搜索的间隔时间不得少于[5５]秒/.test(notice)) {
    return JSON.stringify({view:'limited'});
  }
  const view = document.documentElement.dataset.readerView;
  if (view === 'verify' || document.querySelector('main form .captcha #search_code')) {
    return JSON.stringify({view:'verify'});
  }
  if (/(錯誤原因|错误原因)/.test(notice) && /(請返回並修正|请返回并修正)/.test(notice)) {
    return JSON.stringify({view:'problem'});
  }
  if (view === 'empty') return JSON.stringify({view:'empty'});
  const byId = new Map();
  const text = node => node ? (node.textContent || '').replace(/\s+/g, ' ').trim() : '';
  const keyword = document.querySelector('.module-header .module-title .hot');
  const scope = (keyword && keyword.closest('.module')) || document;
  const links = scope.querySelectorAll('a[href*="/detail/"]');
  for (const a of links) {
    if (a.origin !== home || a.closest('header,footer,nav,.search-hot-history')) continue;
    const match = /^\/detail\/(\d+)\.html$/.exec(a.pathname);
    if (!match) continue;
    const id = Number(match[1]);
    if (!Number.isSafeInteger(id) || id <= 0) continue;
    const info = byId.get(id) || {id, title:'', cover:'', author:'', desc:'', status:'', rank:0};
    const img = a.querySelector('img');
    const heading = text(a.querySelector('.book-title, figcaption, h4, h3'));
    const named = (a.getAttribute('title') || '').trim();
    const alt = img ? img.alt.trim() : '';
    const label = a.childElementCount === 0 ? text(a) : '';
    const rank = heading ? 4 : named ? 3 : alt ? 2 : label ? 1 : 0;
    if (rank > info.rank) {
      info.title = (heading || named || alt || label).slice(0,300);
      info.rank = rank;
    }
    if (img && !info.cover) {
      for (const attr of ['data-src','data-original','src']) {
        const path = (img.getAttribute(attr) || '').trim();
        if (!path || path.length > 3000) continue;
        try {
          const url = new URL(path,document.baseURI);
          if (url.protocol==='https:' && !url.username && !url.password) {
            info.cover = url.href;
            break;
          }
        } catch (_) {}
      }
    }
    if (!info.author) info.author = text(a.querySelector('.book-author, .authorname, .module-slide-author .gray')).replace(/^作者\s*[:：]?\s*/,'').slice(0,200);
    if (!info.desc) info.desc = (text(a.querySelector('.book-desc, .book-summary, .book-desc2')) || text(a.querySelector('p:not(.book-author):not(.authorname)'))).slice(0,500);
    if (info.desc === info.author) info.desc = '';
    if (!info.status) {
      for (const badge of a.querySelectorAll('.tag-small, .book-status, .status')) {
        const status = text(badge);
        if (/^(已?完[結结]|[連连]載中?|连载中?)$/.test(status)) { info.status = status; break; }
      }
    }
    byId.set(id, info);
  }
  const items = Array.from(byId.values()).filter(x=>x.title).slice(0,80);
  return JSON.stringify({view, keyword:text(keyword).slice(0,300), items});
})()

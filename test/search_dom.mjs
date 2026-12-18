// node test/search_dom.mjs   (optional SEARCH_BROWSER=/path/to/chrome)
// Offline, ephemeral browser profile. Only fixture markup is rendered.
import {spawnSync} from 'node:child_process';
import {existsSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {basename, dirname, join} from 'node:path';
import {pathToFileURL} from 'node:url';

const browser = [
  process.env.SEARCH_BROWSER,
  'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe',
  'C:/Program Files/Google/Chrome/Application/chrome.exe',
  '/usr/bin/chromium',
  '/usr/bin/google-chrome',
  '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
].find(path => path && existsSync(path));
if (!browser) throw Error('Set SEARCH_BROWSER to a Chromium browser executable.');

function fixtures(appearance, collect, submit, page) {
  const root = document.documentElement;
  const $ = selector => document.querySelector(selector);
  const checks = [];
  function check(ok, label) {
    if (!ok) throw Error(label);
    checks.push(label);
  }
  function render(html) {
    document.body.innerHTML = html;
    root.removeAttribute('data-reader-search');
    root.removeAttribute('data-reader-view');
    $('#reader-search-appearance')?.remove();
    appearance('dark');
    appearance('dark');
  }
  function contrast(selector) {
    const style = getComputedStyle($(selector));
    function luminance(color) {
      const rgb = color.match(/\d+/g).map(value => value / 255)
        .map(c => c < 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
      return 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2];
    }
    const a = luminance(style.color), b = luminance(style.backgroundColor);
    return (Math.max(a,b) + 0.05) / (Math.min(a,b) + 0.05);
  }
  const form = '<form id="searchForm" action="/search.html"><input id="searchkey"></form>';
  render(form);
  let sent = 0;
  $('#searchForm').submit = () => { sent++; };
  const query = 'EVA 2026 " + ? & #';
  check(submit(query) && sent === 1 && $('#searchkey').value === query, 'literal query in the original form');
  $('#searchForm').action = 'https://example.org/search.html';
  check(!submit(query) && sent === 1, 'external form ignored');
  const header = '<div class="module-header"><h3 class="module-title">' +
    '<b class="hot">Book Two</b>相關共有 2 條記錄</h3></div>';
  const results = '<div><a href="/detail/18.html"><img data-src="/files/18.jpg" alt="Name"></a>' +
    '<a href="/detail/18.html"><h4 class="book-title">Example <em>Book</em></h4>' +
    '<p class="book-author">作者： Author</p><p class="book-desc2">Short description</p>' +
    '<span class="tag-small">連載中</span></a></div>' +
    '<a href="/detail/12.html"><img data-src="/files/12.jpg"><div><h3>Book Two</h3></div></a>' +
    '<a href="https://example.org/detail/22.html">Elsewhere</a>' +
    '<nav><a href="/detail/72.html">Navigation</a></nav>';
  render('<div class="module">' + header + results + '</div>');
  const data = JSON.parse(collect());
  check(data.view === 'results' && data.keyword === 'Book Two', 'detect result section');
  check(data.items.length === 2 && data.items[1].id === 12, 'merge anchors and drop unrelated links');
  const book = data.items[0];
  check(book.id === 18 && book.title === 'Example Book' && book.author === 'Author' &&
    book.desc === 'Short description' && book.status === '連載中' &&
    book.cover === page.origin + '/files/18.jpg', 'retain complete book data');
  check(document.querySelectorAll('.reader-row').length === 1, 'decorate only complete cover rows');
  check($('.reader-row img').loading === 'lazy' && $('.reader-row img').src.endsWith('/files/12.jpg'),
    'web cover retains lazy loading');
  for (let n = 100; n < 200; ++n) {
    const a = document.createElement('a');
    a.href = '/detail/' + n + '.html';
    a.textContent = 'Book ' + n;
    $('.module').append(a);
  }
  check(JSON.parse(collect()).items.length === 80, 'bound result size');
  render('<div class="module">' + header.replace(' 2 ', ' 0 ') + '<div id="pagelink"></div></div>');
  check(JSON.parse(collect()).view === 'empty' && $('.reader-none') &&
    getComputedStyle($('#pagelink')).display === 'none', 'hide paging for explicit empty state');
  render('<div class="no-results">沒有找到</div>');
  check(JSON.parse(collect()).view === 'empty' && $('.reader-empty'), 'explicit empty message');
  render('<main>錯誤原因 抱歉，兩次搜索的間隔時間不得少於 5 秒 請返回並修正</main>');
  check(JSON.parse(collect()).view === 'limited', 'search interval warning');
  render('<main>錯誤原因 暫時無法載入 請返回並修正</main>');
  check(JSON.parse(collect()).view === 'problem', 'site error panel');
  render('<main>Server unavailable</main>');
  check(!JSON.parse(collect()).view, 'unknown page does not mean empty');
  const captcha = '<main><form><label for="search_code">驗證碼</label><div class="captcha">' +
    '<input id="search_code" required><button id="refresh-code" type="button">' +
    '<img id="search-captcha"></button></div><button type="submit">驗證並搜尋</button></form></main>';
  render(form + captcha);
  $('#searchForm').submit = () => { sent++; };
  check(!submit(query) && sent === 1, 'manual verification untouched');
  check(JSON.parse(collect()).view === 'verify' &&
    document.querySelectorAll('.reader-feedback').length === 1, 'decorate verification only once');
  check($('#search_code').getAttribute('enterkeyhint') === 'search', 'keyboard action');
  for (const theme of ['dark', 'light', 'dark']) {
    appearance(theme);
    check(root.dataset.readerSearch === theme && contrast('main') > 4.5 &&
      contrast('#search_code') > 4.5 && contrast('button[type=submit]') > 4.5,
      'readable ' + theme + ' verification');
  }
  $('#refresh-code').click();
  check($('#refresh-code').getAttribute('aria-busy') === 'true', 'refresh starts');
  $('#search-captcha').dispatchEvent(new Event('error'));
  check($('#refresh-code').classList.contains('reader-broken'), 'image error feedback');
  $('#search-captcha').dispatchEvent(new Event('load'));
  check(!$('#refresh-code').classList.contains('reader-broken'), 'image recovery');
  $('#search_code').checkValidity();
  check($('.reader-feedback').textContent.length > 0, 'empty input feedback');
  window.readerSearchDelay = 5000;
  render(form + captcha);
  $('#search_code').value = '1234';
  const attempt = new Event('submit',{cancelable:true});
  $('#search_code').form.dispatchEvent(attempt);
  check(attempt.defaultPrevented && $('#search_code').value === '1234', 'early submit retains input');
  check($('main button[type=submit]').getAttribute('aria-disabled')==='true', 'countdown on challenge');
  page.pathname = '/detail/1.html';
  render(captcha);
  check(!root.dataset.readerSearch && collect() === null, 'reader untouched');
  page.pathname = '/search.html';
  page.origin = 'https://example.org';
  render(captcha);
  check(!root.dataset.readerSearch && collect() === null, 'other websites untouched');
  return checks.length;
}

function asset(file) {
  return readFileSync(new URL('../assets/search/' + file, import.meta.url), 'utf8');
}
const script = asset('appearance.js').replace('__SEARCH_CSS__', () => JSON.stringify(asset('search.css')));
const html = `<!doctype html><meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data:">
<base href="https://www.bilimanga.net/search.html"><body><script>
(function(location) {
  try {
    const appearance = ${script};
    const collect = () => (${asset('collect.js')});
    const submit = ${asset('submit.js')};
    const count = (${fixtures})(appearance, collect, submit, location);
    document.body.textContent = 'PASS ' + count;
  } catch (error) {
    document.body.textContent = 'FAIL ' + error.stack;
  }
})({origin:'https://www.bilimanga.net', pathname:'/search.html', href:'https://www.bilimanga.net/search.html'});
</script>`;
const temp = realpathSync(tmpdir());
const folder = mkdtempSync(join(temp, 'bilimanga-search-'));
try {
  const fixture = join(folder, 'search.html');
  writeFileSync(fixture, html);
  const run = spawnSync(browser, [
    '--headless', '--no-first-run', '--no-default-browser-check',
    '--disable-sync', '--disable-extensions', '--disable-background-networking',
    '--user-data-dir=' + join(folder, 'profile'), '--dump-dom', pathToFileURL(fixture).href,
  ], {windowsHide:true, encoding:'utf8', timeout:30000});
  if (run.error) throw run.error;
  const result = /<body[^>]*>([\s\S]*?)<\/body>/.exec(run.stdout)?.[1].trim();
  if (run.status || !/^PASS \d+$/.test(result)) {
    throw Error(JSON.stringify({result:result?.slice(0,500),status:run.status,stdout:run.stdout.slice(0,240),stderr:run.stderr.slice(0,500)}));
  }
  console.log(result + ' search DOM checks');
} finally {
  if (dirname(realpathSync(folder)) === temp && basename(folder).startsWith('bilimanga-search-')) {
    rmSync(folder, {recursive: true, maxRetries: 8, retryDelay: 150});
  }
}


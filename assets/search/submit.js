(function submitKeyword(query) {
  if (location.origin !== 'https://www.bilimanga.net' || location.pathname !== '/search.html' ||
      document.querySelector('#search_code, #search-captcha')) return false;
  if (/兩次搜索的間隔時間不得少[於于][5５]秒|两次搜索的间隔时间不得少于[5５]秒/.test(
      (document.body?.textContent || '').replace(/\s+/g,''))) return false;
  if (/(錯誤原因|错误原因)/.test(document.body?.textContent || '')) return false;
  const form = document.getElementById('searchForm') ||
               document.querySelector('form[action*="search"]');
  const input = document.getElementById('searchkey') ||
                document.querySelector('input[name="searchkey"]');
  if (!form || !input || input.form !== form) return false;
  const action = new URL(form.action, location.href);
  if (action.origin !== location.origin || action.pathname !== location.pathname ||
      action.username || action.password) return false;
  input.value = query;
  input.dispatchEvent(new Event('input', {bubbles:true}));
  window.readerSearchSent = true;
  form.submit();
  return true;
})

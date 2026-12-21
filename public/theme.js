// Load before the stylesheet so the first paint uses the saved appearance.
const fluxlineTheme = (() => {
  const key = 'fluxline-theme';
  const system = matchMedia('(prefers-color-scheme: dark)');
  const chromeColor = document.querySelector('meta[name="theme-color"]');
  let preference;

  function apply(value) {
    preference = value === 'dark' || value === 'light' ? value : 'system';
    const dark = preference === 'system' ? system.matches : preference === 'dark';
    document.documentElement.dataset.theme = dark ? 'dark' : 'light';
    chromeColor.content = dark ? '#10131e' : '#f7f8fb';
    for (const button of document.querySelectorAll('[data-action="theme"]')) {
      button.setAttribute('aria-pressed', button.dataset.value === preference);
    }
  }

  apply(localStorage.getItem(key));
  system.addEventListener('change', () => {
    if (preference === 'system') apply('system');
  });
  window.addEventListener('storage', event => {
    if (event.key === key || event.key === null) apply(event.newValue);
  });
  return {
    get preference() { return preference; },
    set(value) {
      apply(value);
      localStorage.setItem(key, preference);
    }
  };
})();

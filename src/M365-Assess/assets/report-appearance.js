// Inline before the stylesheet. This script only reads appearance preferences,
// never tenant content. Leave the original renderer's keys intact.
window.reportAppearance = (() => {
  const root = document.documentElement.dataset;
  const read = key => {
    try { return localStorage.getItem(key); } catch { return null; }
  };
  const store = (key, value) => {
    try {
      if (value === null) localStorage.removeItem(key);
      else localStorage.setItem(key, value);
      return true;
    } catch { return false; }
  };
  const aliases = {neon: 'dark', console: 'dark', saas: 'light', 'high-contrast': 'contrast'};
  const valid = (key, values, fallback) => values.includes(key) ? key : fallback;
  const defaults = {
    mode: root.mode === 'system' ? 'system' : aliases[root.theme] || 'dark',
    density: root.density === 'comfort' ? 'comfort' : 'compact',
    scale: 'normal',
  };
  const theme = valid(read('m365-theme'), Object.keys(aliases), null);
  const oldMode = valid(read('m365-mode'), ['light', 'dark'], null);
  // The original renderer saves neon and dark as soon as it opens, so that pair
  // does not show that the viewer picked a theme.
  const untouched = theme === 'neon' && oldMode === 'dark';
  const legacy = theme === 'high-contrast' ? 'contrast'
    : untouched ? defaults.mode : oldMode || aliases[theme] || defaults.mode;
  const initial = {
    mode: valid(read('report-appearance'), ['dark', 'light', 'system', 'contrast'], legacy),
    density: valid(read('report-density') || read('m365-density'), ['compact', 'comfort'], defaults.density),
    scale: valid(read('report-scale') || read('m365-text-scale'), ['normal', 'large', 'xlarge'], defaults.scale),
  };
  const apply = ({mode, density, scale}) => {
    root.mode = root.theme = mode;
    root.density = density;
    root.textScale = scale;
  };
  apply(initial);
  return {initial, defaults, apply, read, store};
})();

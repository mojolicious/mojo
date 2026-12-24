import 'bootstrap/dist/css/bootstrap.css';
import './css/highlight-mojo-dark.css';
import './css/mojo.css';
import {Tooltip} from 'bootstrap';
import hljs from 'highlight.js/lib/core';
import bash from 'highlight.js/lib/languages/bash';
import css from 'highlight.js/lib/languages/css';
import diff from 'highlight.js/lib/languages/diff';
import javascript from 'highlight.js/lib/languages/javascript';
import json from 'highlight.js/lib/languages/json';
import mojolicious from 'highlight.js/lib/languages/mojolicious';
import perl from 'highlight.js/lib/languages/perl';
import plaintext from 'highlight.js/lib/languages/plaintext';
import sql from 'highlight.js/lib/languages/sql';
import xml from 'highlight.js/lib/languages/xml';

const languages = {bash, css, diff, javascript, json, mojolicious, perl, plaintext, sql, xml};
for (const [name, language] of Object.entries(languages)) {
  hljs.registerLanguage(name, language);
}
hljs.highlightAll();

for (const tooltip of document.querySelectorAll('[data-bs-toggle="tooltip"]')) {
  new Tooltip(tooltip);
}

const toggle = document.querySelector('.theme-toggle');
toggle.addEventListener('click', () => {
  const isDark = document.documentElement.dataset.bsTheme !== 'dark';
  const theme = isDark ? 'dark' : 'light';
  document.documentElement.dataset.bsTheme = theme;
  toggle.setAttribute('aria-checked', isDark);

  // The server renders the right theme on the next request (no flash)
  document.cookie = `mojo_theme=${theme}; path=/; max-age=31536000; samesite=lax`;
});

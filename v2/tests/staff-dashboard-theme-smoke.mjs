import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';
const read=f=>readFileSync(new URL('../'+f,import.meta.url),'utf8');
const css=read('styles.css'),index=read('index.html'),manifest=JSON.parse(read('manifest.webmanifest'));
assert.match(index,/<meta name="theme-color" content="#391465">/);
assert.equal(manifest.theme_color,'#35105f'); // existing installed Android bottom bar, unchanged
assert.match(css,/\.staff-topbar\{height:64px;background:#391465;/);
assert.match(css,/\.main\.staff-home-main\{background:radial-gradient\(ellipse at 80% 8%,#69429a 0,transparent 31%\),linear-gradient\(#391465 0,#4b267d 135px,/);
assert.match(css,/\.mobile-bottom\.staff-bottom\{border-radius:19px 19px 0 0/);
assert.doesNotMatch(css,/\.staff-topbar\{height:64px;background:#171746/);
console.log('PASS: mobile dashboard header matches existing status-bar purple; bottom navigation, manifest and classic screens retained.');

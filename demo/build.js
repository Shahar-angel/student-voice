// Builds the static demo site: the demo page, the in-memory Google stand-ins from the tests, and the real Code.gs and Index.html.
// Usage: node demo/build.js <outDir>   (GitHub Actions publishes <outDir> to GitHub Pages, see .github/workflows/demo.yml)
const fs = require('fs');
const path = require('path');
const root = path.join(__dirname, '..');
const out = path.resolve(process.argv[2] || path.join(root, '_site'));
const read = (p) => fs.readFileSync(path.join(root, p), 'utf8');

fs.mkdirSync(out, { recursive: true });
fs.writeFileSync(path.join(out, 'index.html'), read('demo/index.html'));
fs.writeFileSync(path.join(out, 'gas-mock.js'), read('tests/gas-mock.js'));
fs.writeFileSync(path.join(out, 'code.js'), read('apps-script/Code.gs'));
fs.writeFileSync(path.join(out, 'index-html.js'), 'window.INDEX_HTML = ' + JSON.stringify(read('apps-script/Index.html')) + ';');
fs.writeFileSync(path.join(out, '.nojekyll'), '');
console.log('demo built in ' + out);

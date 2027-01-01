// Puts the app into preview/out as a web page, only to look at the screens.
const path = require('path'), fs = require('fs');
const out = path.join(__dirname, 'out');
fs.mkdirSync(out, {recursive: true});
require('esbuild').build({
  entryPoints: [path.join(__dirname, 'main.tsx')], bundle: true, outdir: out, publicPath: './', jsx: 'automatic', define: {'process.env.NODE_ENV': '"production"', __DEV__: 'false', global: 'window', ...(process.env.SIGN_IN ? {__SIGN_IN__: JSON.stringify(process.env.SIGN_IN)} : {})},
  resolveExtensions: ['.web.tsx', '.web.ts', '.web.js', '.tsx', '.ts', '.js', '.json'], loader: {'.png': 'dataurl', '.js': 'jsx'},
  plugins: [{name: 'rn', setup(b) { b.onResolve({filter: /^react-native$/}, () => ({path: path.join(__dirname, 'rn.tsx')})); }}],
}).then(() => fs.writeFileSync(path.join(out, 'index.html'), '<!doctype html><meta charset="utf-8"><style>html,body,#root{height:100%;margin:0;background:#071A18;overflow:hidden;font-family:Roboto,Arial,sans-serif}#root{display:flex}*{outline:none!important}</style><div id="root"></div><script src="main.js"></script>')).catch(() => process.exit(1));

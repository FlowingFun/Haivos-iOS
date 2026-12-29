import {build} from 'esbuild'
import fs from 'node:fs'
import path from 'node:path'
const read=p=>fs.readFileSync(p,'utf8')
const base='node_modules/katex/dist/'
const css=read(base+'katex.min.css').replace(/src:url\((fonts\/[^)]+\.woff2)\)[^}]+/g,
  (_,file)=>'src:url(data:font/woff2;base64,'+fs.readFileSync(base+file).toString('base64')+') format("woff2")')
const notices=new Map()
function save(name,contents){
  const dir='../../Haivos/Assets.xcassets/'+name+'.dataset/'
  fs.mkdirSync(dir,{recursive:true})
  fs.writeFileSync(dir+'Contents.json',JSON.stringify({data:[{filename:name+'.txt',idiom:'universal'}],
    info:{author:'xcode',version:1}},null,2)+'\n')
  fs.writeFileSync(dir+name+'.txt',contents.trimEnd()+'\n')
}
for (const [name,file] of Object.entries({FormulaKit:'math',ScriptKit:'script',ChartKit:'chart',DiagramKit:'diagram'})){
  const result=await build({entryPoints:[file+'.mjs'],bundle:true,minify:true,write:false,
    target:'safari17',supported:{'template-literal':false},metafile:true,legalComments:'inline',define:{KATEX_CSS:JSON.stringify(css),'process.env.NODE_ENV':'"production"'}})
  save(name,result.outputFiles[0].text)
  for(const input of Object.keys(result.metafile.inputs)){
    const match=input.match(/^(.*node_modules\/(?:@[^/]+\/)?[^/]+)\//)
    if(!match || notices.has(match[1])) continue
    const dir=match[1],pkg=JSON.parse(read(path.join(dir,'package.json')))
    const files=fs.readdirSync(dir).filter(f=>/^(license|licence|notice|copying)([.-].*)?$/i.test(f) && fs.statSync(path.join(dir,f)).isFile())
    if(pkg.name==="fastdom") files.push("README.md")
    notices.set(dir,[pkg.name+' '+pkg.version+' ('+pkg.license+')',...files.map(f=>read(path.join(dir,f)))].join('\n'))
    if(!files.length) console.warn('Missing notice:',dir)
  }
}
save('RendererLicenses',[...notices.values()].sort().join('\n\n').replace(/[ \t]+$/gm,''))

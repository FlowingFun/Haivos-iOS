import katex from 'katex'
import MarkdownIt from 'markdown-it'

const style = document.createElement('style')
style.textContent = KATEX_CSS
document.head.append(style)
const md = new MarkdownIt({html:false, breaks:true}).disable(['image','autolink','link'])
const delimiters = [['\\[','\\]',true], ['\\(','\\)',false], ['$$','$$',true], ['$','$',false]]
md.inline.ruler.before('escape','formula',(state,silent) => {
  const {src,pos,posMax} = state
  const pair = delimiters.find(([open]) => src.startsWith(open,pos))
  if (!pair) return false
  const [open,close,display] = pair
  const start = pos + open.length
  if (open === '$' && /\s/.test(src[start])) return false
  let end = start
  while (end < posMax) {
    if (src.startsWith(close,end)) break
    end += src[end] === '\\' ? 2 : 1
  }
  // Leave a streaming formula untouched until its closing delimiter arrives.
  if (end >= posMax && open !== '$') {
    if (!silent) state.pending += src.slice(pos,posMax)
    state.pos = posMax
    return true
  }
  if (end >= posMax || end === start || (open === '$' && (/\s/.test(src[end-1]) || /\d/.test(src[end+1])))) return false
  if (!silent) {
    const token = state.push('formula','',0)
    token.content = src.slice(start,end)
    token.markup = open
    token.meta = {display,close}
  }
  state.pos = end + close.length
  return true
})
md.renderer.rules.formula = (tokens,i) => {
  const t=tokens[i]
  try {
    return katex.renderToString(t.content, {displayMode:t.meta.display, throwOnError:true,
      trust:false, maxExpand:500, maxSize:20, strict:'ignore', output:'htmlAndMathml'})
  } catch {
    return md.utils.escapeHtml(t.markup+t.content+t.meta.close)
  }
}
const root=document.getElementById('math')
function report() {
  window.webkit?.messageHandlers?.height?.postMessage(Math.ceil(root.getBoundingClientRect().height))
}
new ResizeObserver(report).observe(root)
window.typeset = (source, size, line, weight) => {
  root.style.fontSize=size+'px'
  root.style.lineHeight=line+'px'
  root.style.fontWeight=weight
  root.innerHTML=md.renderInline(source)
  report()
  document.fonts.ready.then(report)
}

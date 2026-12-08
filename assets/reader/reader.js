// BookHeaven <-> foliate-js bridge.
// Dart calls window.bhOpen(cfg) after the page loads; events go back through
// flutter_inappwebview's callHandler.
import { makeBook } from '../foliate/view.js'
import { Overlayer } from '../foliate/overlayer.js'

const send = (name, ...args) => {
  try { return window.flutter_inappwebview?.callHandler(name, ...args) } catch (e) { return null }
}
const status = msg => { const s = document.getElementById('status'); if (s) s.textContent = msg || '' }

let view = null
let cfg = null
let lastSel = null
let selTimer = null
const annotationsByIndex = new Map()

// ---------------------------------------------------------------- styles

const themeColors = {
  light: { bg: '#ffffff', fg: '#1d1b20', link: '#2a5db0' },
  sepia: { bg: '#f4ecd8', fg: '#433422', link: '#8a4b14' },
  dark: { bg: '#1e1e22', fg: '#dedbe2', link: '#9cc1ff' },
  black: { bg: '#000000', fg: '#d6d2ca', link: '#8fb4ff' },
}

const fontStacks = {
  publisher: null,
  serif: '"Literata", "Noto Serif", "Noto Serif CJK JP", "Noto Serif CJK SC", Georgia, serif',
  sans: '"Inter", "Noto Sans", "Noto Sans CJK JP", "Noto Sans CJK SC", Roboto, sans-serif',
  atkinson: '"Atkinson Hyperlegible", "Noto Sans", sans-serif',
  'serif-jp': '"Noto Serif CJK JP", "Noto Serif JP", serif',
  'sans-jp': '"Noto Sans CJK JP", "Noto Sans JP", sans-serif',
  'serif-sc': '"Noto Serif CJK SC", "Noto Serif SC", serif',
  'sans-sc': '"Noto Sans CJK SC", "Noto Sans SC", sans-serif',
}

function buildCss(s) {
  const t = themeColors[s.theme] || themeColors.light
  const dark = s.theme === 'dark' || s.theme === 'black'
  document.documentElement.style.setProperty('--bh-bg', t.bg)
  let family = fontStacks[s.font]
  if (family === undefined && s.font) family = `"${s.font}", serif`
  const fontFaces = (s.userFonts || []).map(f =>
    `@font-face { font-family: "${f.family}"; src: url("${f.url}"); }`).join('\n')
  const before = `
    ${fontFaces}
    html { color-scheme: ${dark ? 'dark' : 'light'}; }
    p, li, blockquote, dd {
      line-height: ${s.lineHeight};
      text-align: ${s.justify ? 'justify' : 'start'};
      -webkit-hyphens: ${s.hyphenate ? 'auto' : 'manual'};
      hyphens: ${s.hyphenate ? 'auto' : 'manual'};
      widows: 2; orphans: 2;
    }
    pre { white-space: pre-wrap !important; }
  `
  const after = `
    html { font-size: ${s.fontSize}% !important; background: ${t.bg} !important; color: ${t.fg} !important; }
    body { background: transparent !important; color: ${t.fg} !important; }
    ${family ? `body, p, div, span, li, blockquote, dd, dt, td, h1, h2, h3, h4, h5, h6 { font-family: ${family} !important; }` : ''}
    ${s.theme !== 'light' ? `p, div, span, li, blockquote, dd, dt, td, h1, h2, h3, h4, h5, h6, em, i, b, strong, small, font {
       color: ${t.fg} !important; background-color: transparent !important; }` : ''}
    a:link, a:visited { color: ${t.link} !important; }
    ${s.forceVertical ? 'html { writing-mode: vertical-rl !important; -webkit-writing-mode: vertical-rl !important; }' : ''}
    ${dark ? 'img { filter: brightness(0.85); }' : ''}
    ::selection { background: rgba(255, 200, 0, 0.4); }
  `
  return [before, after]
}

function applyStyle(s) {
  if (!view?.renderer) return
  cfg.style = s
  view.renderer.setStyles?.(buildCss(s))
  view.renderer.setAttribute('flow', s.flow === 'scrolled' ? 'scrolled' : 'paginated')
  view.renderer.setAttribute('gap', `${s.margin}%`)
  view.renderer.setAttribute('margin', '36px')
  view.renderer.setAttribute('max-inline-size', '720px')
  view.renderer.setAttribute('max-column-count', String(s.columns || 2))
  if (s.animated) view.renderer.setAttribute('animated', '')
  else view.renderer.removeAttribute('animated')
}
window.bhSetStyle = s => applyStyle(s)

// ------------------------------------------------------------------- open

function flatToc(items, depth = 0, out = []) {
  for (const it of items || []) {
    let index = null
    try { index = view.book.resolveHref?.(it.href)?.index ?? null } catch (e) {}
    out.push({ label: (it.label || '').trim(), href: it.href, depth, index })
    if (it.subitems?.length) flatToc(it.subitems, depth + 1, out)
  }
  return out
}

const metaString = x => {
  if (!x) return ''
  if (typeof x === 'string') return x
  if (Array.isArray(x)) return x.map(metaString).join(', ')
  if (x.name) return metaString(x.name)
  const k = Object.keys(x)
  return k.length ? String(x[k[0]]) : ''
}

function logGpu() {
  try {
    const gl = document.createElement('canvas').getContext('webgl')
    const ext = gl && gl.getExtension('WEBGL_debug_renderer_info')
    console.log('GPU: ' + (ext ? gl.getParameter(ext.UNMASKED_RENDERER_WEBGL) + ' / ' + gl.getParameter(ext.UNMASKED_VENDOR_WEBGL) : 'unknown')
      + `; viewport ${innerWidth}x${innerHeight} @${devicePixelRatio}`)
  } catch (e) { console.log('GPU: ' + e) }
}

window.bhOpen = async (c) => {
  cfg = c
  logGpu()
  status('Opening…')
  try {
    const res = await fetch(c.url)
    if (!res.ok) throw new Error(`HTTP ${res.status}`)
    const file = new File([await res.blob()], c.name)
    view = document.createElement('foliate-view')
    document.body.append(view)
    view.addEventListener('relocate', onRelocate)
    view.addEventListener('load', onLoad)
    view.addEventListener('draw-annotation', e => {
      const { draw, annotation } = e.detail
      if (annotation.kind === 'underline') draw(Overlayer.underline, { color: annotation.color || '#e53935' })
      else draw(Overlayer.highlight, { color: annotation.color || 'rgba(255,214,0,0.45)' })
    })
    view.addEventListener('show-annotation', e => send('annotationTapped', e.detail.value))
    view.addEventListener('create-overlay', e => {
      const list = annotationsByIndex.get(e.detail.index)
      if (list) for (const a of list) view.addAnnotation(a)
    })
    view.addEventListener('external-link', e => {
      e.preventDefault()
      send('externalLink', e.detail.a?.href || e.detail.href_)
    })
    await view.open(file)
    const book = view.book
    const lang = metaString(book.metadata?.language)
    const isVertical = book.dir === 'rtl' || false
    c.style.forceVertical = !!(c.style.verticalJa && /^ja/i.test(lang || c.lang || ''))
    applyStyle(c.style)
    setAnnotations(c.annotations || [])
    send('opened', {
      title: metaString(book.metadata?.title),
      author: metaString(book.metadata?.author),
      language: lang,
      toc: flatToc(book.toc),
      sections: book.sections.length,
      rtl: isVertical,
    })
    await view.init({ lastLocation: c.lastCfi || null, showTextStart: !c.lastCfi })
    status('')
  } catch (e) {
    status('Could not open this book.')
    send('error', String(e?.message || e))
  }
}

function setAnnotations(list) {
  annotationsByIndex.clear()
  for (const a of list) {
    try {
      const r = view.resolveNavigation(a.value)
      if (r == null || r.index == null) continue
      if (!annotationsByIndex.has(r.index)) annotationsByIndex.set(r.index, [])
      annotationsByIndex.get(r.index).push(a)
    } catch (e) {}
  }
  // Draw on the visible section right away.
  for (const { index } of view.renderer.getContents?.() || []) {
    for (const a of annotationsByIndex.get(index) || []) view.addAnnotation(a)
  }
}
window.bhSetAnnotations = list => setAnnotations(list)
window.bhAddAnnotation = a => {
  const r = view.resolveNavigation(a.value)
  if (r?.index != null) {
    if (!annotationsByIndex.has(r.index)) annotationsByIndex.set(r.index, [])
    annotationsByIndex.get(r.index).push(a)
  }
  return view.addAnnotation(a)
}
window.bhRemoveAnnotation = value => {
  for (const [k, list] of annotationsByIndex) annotationsByIndex.set(k, list.filter(a => a.value !== value))
  return view.deleteAnnotation({ value })
}

// --------------------------------------------------------------- navigation

window.bhNext = () => view?.next()
window.bhPrev = () => view?.prev()
window.bhLeft = () => view?.goLeft()
window.bhRight = () => view?.goRight()
window.bhGoTo = target => view?.goTo(target)
window.bhGoToFraction = f => view?.goToFraction(f)
window.bhClearSelection = () => {
  for (const { doc } of view?.renderer?.getContents?.() || []) doc?.getSelection()?.removeAllRanges()
  lastSel = null
}
window.bhGetSelection = () => lastSel

function onRelocate(e) {
  const d = e.detail
  let text = ''
  try { text = d.range?.toString()?.replace(/\s+/g, ' ').trim().slice(0, 240) || '' } catch (err) {}
  send('relocate', {
    cfi: d.cfi,
    fraction: d.fraction ?? 0,
    index: d.section?.current ?? 0,
    sectionHref: (() => { try { return String(view.book.sections[d.section?.current]?.id ?? '') } catch (err) { return '' } })(),
    sections: d.section?.total ?? 0,
    tocLabel: d.tocItem?.label?.trim() ?? null,
    tocHref: d.tocItem?.href ?? null,
    page: d.location?.current ?? null,
    pages: d.location?.total ?? null,
    text,
  })
}

// ------------------------------------------------------------ text events

const BLOCK = 'p, div, li, blockquote, dd, dt, td, h1, h2, h3, h4, h5, h6, section, article'

function selectionInfo(doc, index) {
  const sel = doc.getSelection()
  if (!sel || sel.isCollapsed || sel.rangeCount === 0) return null
  const range = sel.getRangeAt(0)
  const text = sel.toString().trim()
  if (!text) return null
  let cfi = null
  try { cfi = view.getCFI(index, range) } catch (e) {}
  const startEl = range.startContainer.nodeType === 1 ? range.startContainer : range.startContainer.parentElement
  const block = startEl?.closest?.(BLOCK) || doc.body
  // Text of the block, with ruby readings removed so offsets match visible text.
  const pre = doc.createRange()
  pre.selectNodeContents(block)
  pre.setEnd(range.startContainer, range.startOffset)
  const blockText = (block.textContent || '')
  const offset = pre.toString().length
  const following = blockText.slice(offset, offset + 40)
  // Sentence around the selection.
  const enders = /[.!?。！？…]/
  let s = offset
  while (s > 0 && !enders.test(blockText[s - 1]) && offset - s < 300) s--
  let t = offset + text.length
  while (t < blockText.length && !enders.test(blockText[t]) && t - offset < 300) t++
  const sentence = blockText.slice(s, Math.min(blockText.length, t + 1)).replace(/\s+/g, ' ').trim()
  const r = range.getBoundingClientRect()
  const fr = doc.defaultView.frameElement?.getBoundingClientRect() || { left: 0, top: 0 }
  return {
    text, cfi, index, following, sentence,
    before: blockText.slice(Math.max(0, offset - 40), offset),
    rect: { left: r.left + fr.left, top: r.top + fr.top, right: r.right + fr.left, bottom: r.bottom + fr.top },
    vw: window.innerWidth, vh: window.innerHeight,
  }
}

function onLoad(e) {
  const { doc, index } = e.detail
  doc.addEventListener('selectionchange', () => {
    clearTimeout(selTimer)
    selTimer = setTimeout(() => {
      const info = selectionInfo(doc, index)
      if (info) { lastSel = info; send('selection', info) }
      else if (lastSel) { lastSel = null; send('selectionCleared') }
    }, 350)
  })
  doc.addEventListener('click', ev => {
    if (ev.defaultPrevented) return
    if (ev.target?.closest?.('a[href]')) return
    const sel = doc.getSelection()
    if (sel && !sel.isCollapsed) return
    const fr = doc.defaultView.frameElement?.getBoundingClientRect() || { left: 0, top: 0 }
    const x = (ev.clientX + fr.left) / window.innerWidth
    const y = (ev.clientY + fr.top) / window.innerHeight
    const zone = x < 0.28 ? 'left' : x > 0.72 ? 'right' : 'center'
    send('tap', { zone, x, y })
  })
}

// ------------------------------------------------- text extraction for TTS

const SKIP = new Set(['SCRIPT', 'STYLE', 'HEAD', 'NAV', 'SVG', 'MATH', 'RP', 'IMG'])
const BLOCKS = new Set(['P', 'DIV', 'H1', 'H2', 'H3', 'H4', 'H5', 'H6', 'LI', 'BLOCKQUOTE', 'PRE', 'DT', 'DD', 'TR',
  'SECTION', 'ARTICLE', 'HEADER', 'FOOTER', 'FIGCAPTION', 'TD', 'TH', 'HR', 'BR'])

function docToParas(root, useRuby) {
  const out = []
  let buf = ''
  let heading = false
  const flush = () => {
    const t = buf.replace(/[\s ]+/g, ' ').trim()
    buf = ''
    if (t) out.push({ text: t, isHeading: heading })
    heading = false
  }
  const walk = n => {
    if (n.nodeType === 3) { buf += n.data; return }
    if (n.nodeType !== 1) return
    const tag = n.tagName.toUpperCase()
    if (SKIP.has(tag)) return
    const type = (n.getAttributeNS?.('http://www.idpf.org/2007/ops', 'type') || n.getAttribute?.('epub:type') || '')
    if (/footnote|endnote|rearnote/.test(type)) return
    if (tag === 'RUBY') {
      if (useRuby) {
        const rt = Array.from(n.children).filter(c => c.tagName.toUpperCase() === 'RT').map(c => c.textContent).join('')
        if (rt.trim()) { buf += rt; return }
      }
      for (const c of n.childNodes) {
        if (c.nodeType === 1 && ['RT', 'RP'].includes(c.tagName.toUpperCase())) continue
        walk(c)
      }
      return
    }
    if (tag === 'RT') return
    const block = BLOCKS.has(tag)
    if (block) flush()
    if (/^H[1-6]$/.test(tag)) heading = true
    for (const c of n.childNodes) walk(c)
    if (block) flush()
  }
  if (root) walk(root)
  flush()
  return out
}

window.bhExtract = async (url, name, useRuby) => {
  const res = await fetch(url)
  const file = new File([await res.blob()], name)
  const book = await makeBook(file)
  const titles = new Map()
  const walkToc = items => {
    for (const it of items || []) {
      try {
        const r = book.resolveHref?.(it.href)
        if (r && r.index != null && !titles.has(r.index)) titles.set(r.index, (it.label || '').trim())
      } catch (e) {}
      walkToc(it.subitems)
    }
  }
  walkToc(book.toc)
  const chapters = []
  for (let i = 0; i < book.sections.length; i++) {
    const s = book.sections[i]
    if (s.linear === 'no') continue
    let doc = null
    try { doc = await s.createDocument() } catch (e) { continue }
    if (!doc) continue
    const paras = docToParas(doc.body || doc.documentElement, useRuby)
    const chars = paras.reduce((a, p) => a + p.text.length, 0)
    if (chars < 2) continue
    const heading = paras.find(p => p.isHeading)?.text
    chapters.push({
      index: chapters.length,
      title: titles.get(i) || heading || `Chapter ${chapters.length + 1}`,
      href: String(s.id ?? i),
      paragraphs: paras,
    })
  }
  return JSON.stringify({
    title: metaString(book.metadata?.title),
    language: metaString(book.metadata?.language),
    chapters,
  })
}

send('pageReady')

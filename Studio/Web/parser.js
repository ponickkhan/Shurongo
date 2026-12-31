// Input is JSON text. No project module or project-supplied configuration is evaluated.
import {parse as javascript} from '@babel/parser'
import {parse as html} from 'parse5'
import * as css from 'css-tree'
import PHP from 'php-parser'
import {parser as python} from '@lezer/python'

const php = new PHP({parser:{version:'8.4'},ast:{withPositions:true}})
const optional = new Set('html head body p li dt dd rt rp optgroup option colgroup thead tbody tfoot tr td th'.split(' '))
const empty = new Set('area base br col embed hr img input link meta param source track wbr'.split(' '))
function walk(root, visit) {
  const queue=[root]
  while (queue.length) {
    const node=queue.pop()
    if (!node || typeof node!=='object') continue
    visit(node)
    for (const key of Object.keys(node).reverse())
      if (!['loc','extra','tokens','comments','leadingComments','trailingComments'].includes(key)) queue.push(node[key])
  }
}
function inspect(path, source) {
  const ext=path.split('.').pop().toLowerCase()
  const symbols=new Set(), imports=new Set(), errors=new Set()
  const add=(line,kind,name)=>{if (name) symbols.add(line+' '+kind+' '+String(name).slice(0,140))}
  const ref=value=>{if (typeof value==='string' && value && !/^(?:[a-z]+:|\/\/|#)/i.test(value)) imports.add(value.split(/[?#]/)[0])}
  const error=(line,msg)=>{if(errors.size<10)errors.add('line '+(line||1)+' · '+String(msg).slice(0,180))}
  function js(text,offset=0,mode='unambiguous'){
    const root=javascript(text,{sourceType:mode,startLine:offset+1,plugins:['jsx','importAttributes','decorators-legacy'],createImportExpressions:true})
    walk(root,n=>{
      if(!n.type || !n.loc)return
      const line=n.loc.start.line
      switch(n.type){
        case 'FunctionDeclaration':case 'ClassDeclaration':case 'FunctionExpression':case 'ClassExpression':
          add(line,n.type.startsWith('Class')?'class':'function',n.id?.name);break
        case 'VariableDeclarator':
          walk(n.id,id=>{if(id.type==='Identifier')add(line,'binding',id.name)});break
        case 'ObjectMethod':case 'ClassMethod':case 'ClassPrivateMethod':case 'ClassProperty':case 'ObjectProperty':
          add(line,'member',n.key?.name||n.key?.id?.name||n.key?.value);break
        case 'ImportDeclaration':case 'ExportNamedDeclaration':case 'ExportAllDeclaration':case 'ImportExpression':ref(n.source?.value);break
        case 'CallExpression':if(n.callee?.name==='require')ref(n.arguments[0]?.value);break
      }
    })
  }
  function styles(text,offset=0,context='stylesheet'){
    // CSS recovers at EOF. Reject unfinished blocks even when the parser repairs them.
    const stack=[]
    css.tokenize(text,(t,start,end)=>{
      const token=text.slice(start,end)
      if(t===css.tokenTypes.Function || ['(','[','{'].includes(token))stack.push(token.slice(-1))
      if([')',']','}'].includes(token) && stack.pop()!=='([{'[')]}'.indexOf(token)])error(offset+text.slice(0,start).split('\n').length,'Unexpected '+token)
      if(t===css.tokenTypes.Comment && !token.endsWith('*/'))error(offset+1,'Unclosed comment')
    })
    if(stack.length)error(offset+text.split('\n').length,'Unclosed '+stack.pop())
    const root=css.parse(text,{context,positions:true,line:offset+1,onParseError:e=>error(e.line,e.message)})
    css.walk(root,node=>{
      const line=node.loc?.start.line
      if(node.type==='Selector')add(line,'selector',css.generate(node))
      if(node.type==='Atrule'){
        add(line,'@'+node.name,node.prelude && css.generate(node.prelude))
        if(node.name==='import' && node.prelude)ref(node.prelude.children.first?.value)
      }
      if(node.type==='Url')ref(node.value)
      if(node.type==='Declaration'){
        if(node.property.startsWith('--'))add(line,'variable',node.property)
        else if(/^(color|display|position|opacity|font-size|margin|padding|width|height|background-color)$/i.test(node.property)){
          const value=css.generate(node.value)
          if(!value.includes('(') && !css.lexer.matchProperty(node.property,node.value).matched)error(line,'Invalid '+node.property+' value')
        }
      }
    })
  }
  function markup(text){
    const root=html(text,{sourceCodeLocationInfo:true,onParseError:e=>{if(e.code!=='missing-doctype')error(e.startLine,e.code)}})
    const todo=[root]
    while(todo.length){
      const n=todo.pop(),t=n.tagName,loc=n.sourceCodeLocation
      if(n.childNodes)todo.push(...n.childNodes.slice().reverse())
      if(n.content)todo.push(n.content)
      if(!t||!loc)continue
      const a=Object.fromEntries(n.attrs.map(x=>[x.name,x.value])),line=loc.startLine
      if(n.namespaceURI==='http://www.w3.org/1999/xhtml' && !optional.has(t) && !empty.has(t) && !loc.endTag)error(line,'Missing </'+t+'>')
      if(a.id || a.class || ['title','main','form','section','article','nav','header','footer','h1','h2','h3'].includes(t))
        add(line,'element',t+(a.id?'#'+a.id:'')+(a.class?'.'+a.class.trim().split(/\s+/).join('.'):''))
      if(a.src)ref(a.src)
      if(a.href)ref(a.href)
      if(a.style)styles(a.style,line-1,'declarationList')
      if(t==='script'||t==='style'){
        const body=n.childNodes.map(c=>c.value||'').join(''),offset=loc.startTag.endLine-1
        if(t==='style' && (!a.type||a.type==='text/css'))styles(body,offset)
        if(t==='script' && !a.src && (!a.type || /^(module|(text|application)\/(java|ecma)script)$/.test(a.type)))js(body,offset,a.type==='module'?'module':'script')
      }
    }
  }
  function backend(text){
    const root=php.parseCode(text,path)
    let namespace=''
    walk(root,n=>{
      if(!n.kind || !n.loc)return
      const line=n.loc.start.line
      if(n.kind==='namespace')namespace=n.name||''
      if(['namespace','class','trait','interface','enum','function','method','constant','property','enumcase'].includes(n.kind)){
        const name=typeof n.name==='string'?n.name:n.name?.name
        const prefix=namespace && ['class','trait','interface','enum','function'].includes(n.kind)?namespace+'\\':''
        if(name)add(line,n.kind,prefix+name)
      }
      if(n.kind==='usegroup')for(const item of n.items)ref(((n.name?n.name+'\\':'')+item.name).replace(/\\/g,'/'))
      if(n.kind==='name' && n.name)ref(((n.resolution==='uqn' && namespace?namespace+'\\':'')+n.name).replace(/\\/g,'/'))
      if(n.kind==='include'){
        const v=n.target
        if(v.kind==='string')ref(v.value)
        else if(v.type==='.' && v.left.value==='__DIR__' && v.right.kind==='string')ref('.'+v.right.value)
      }
    })
  }
  if(ext==='py'){
    // Only inspect syntax tree nodes. Never import or execute project modules.
    const lines=source.split('\n'), starts=[0]
    for(const line of lines) starts.push(starts[starts.length-1]+line.length+1)
    let line=0
    python.parse(source).iterate({enter(n){
      while(starts[line+1]<=n.from)line++
      if(n.type.isError)error(line+1,'Invalid Python')
      if(n.name==='ClassDefinition'||n.name==='FunctionDefinition'){
        symbols.add((line+1)+' '+lines[line].trim().slice(0,136))
      }
      if(n.name!=='ImportStatement')return
      const stmt=source.slice(n.from,n.to).replace(/#[^\n]*/g,'').replace(/[\\()\n]/g,' ')
      const parts=stmt.match(/^(?:from\s+([\w.]+)\s+)?import\s+(.+)$/)
      if(!parts)return
      const from=parts[1]||'', level=from.match(/^\.+/)?.[0].length||0
      const base=(level?'../'.repeat(level-1)+'./':'')+from.slice(level).replaceAll('.','/')
      if(base)imports.add(base)
      for(const alias of parts[2].split(',')){
        const name=alias.trim().split(/\s+/)[0].replaceAll('.','/')
        if(name&&name!=='*') imports.add(base?base.replace(/\/$/,'')+'/'+name:name)
      }
    }})
    return {symbols:[...symbols],imports:[...imports],errors:[...errors],kind:errors.size?'invalid Python':'AST'}
  }
  const lang=({php:'PHP',phtml:'PHP',html:'HTML',htm:'HTML',css:'CSS'})[ext]||'JavaScript'
  try{
    if(lang==='PHP')backend(source)
    else if(lang==='HTML')markup(source)
    else if(lang==='CSS')styles(source)
    else js(source,0,ext==='mjs'?'module':ext==='cjs'?'commonjs':'unambiguous')
  }catch(e){error(e.loc?.line || e.lineNumber || e.line,e.message)}
  return {symbols:[...symbols],imports:[...imports],errors:[...errors],kind:errors.size?'invalid '+lang:lang+' AST'}
}
export function scan(json){
  return JSON.stringify(Object.fromEntries(Object.entries(JSON.parse(json)).map(([file,text])=>[file,inspect(file,text)])))
}

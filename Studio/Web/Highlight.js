Prism.languages.insertBefore('python','punctuation',{
    'class-name': /\b[A-Z][a-zA-Z0-9_]+\b/,
    'function': /\b[a-z_]\w*(?=\s*\()/
})
// No DOM or generated HTML. Offsets, like NSTextStorage, count UTF-16 code units.
function studioTokens(code, language) {
    const grammar = Prism.languages[language]
    if (!grammar) return null
    const styles = {
        comment:'comment', prolog:'comment', doctype:'comment', docstring:'comment',
        keyword:'keyword', tag:'keyword', builtin:'type', 'class-name':'type',
        package:'type', namespace:'type', 'class-name-definition':'type',
        property:'property', 'attr-name':'property', parameter:'variable',
        variable:'variable', constant:'constant', symbol:'constant', boolean:'constant',
        punctuation:'punctuation', operator:'operation', important:'keyword', delimiter:'delimiter',
        string:'string', char:'string', 'attr-value':'string', 'template-string':'string',
        selector:'function', function:'function','function-definition':'function',
        number:'number', regex:'number', decorator:'function', atrule:'keyword'
    }
    const ranges = []
    let offset=0
    function visit(node,tone) {
        if (typeof node==='string') {
            if (tone && /\S/.test(node)) {
                if(tone==='keyword' && /^(?:int|bool|float|string|array|void|object|mixed|never|iterable|callable)$/.test(node))tone='type'
                if(node==='__DIR__'||node==='__FILE__')tone='constant'
                ranges.push([offset,node.length,tone])
            }
            offset+=node.length
        } else if (Array.isArray(node)) {
            for(const part of node) visit(part,tone)
        } else {
            let style=styles[node.type]
            for(const alias of [].concat(node.alias||[])) style=style||styles[alias]
            visit(node.content,style||tone)
        }
    }
    const env={code,language,grammar}
    Prism.hooks.run('before-tokenize',env)
    env.tokens=Prism.tokenize(env.code,env.grammar)
    Prism.hooks.run('after-tokenize',env)
    visit(env.tokens,null)
    return offset===code.length ? JSON.stringify(ranges) : null
}

// Prova sintética, sem cliente Supabase nem permissão de publicar.
// O formato enquadra os objetos dentro da cifra. Nenhum caminho é extraído antes do GCM.
import { createHash, createCipheriv, createDecipheriv, randomBytes } from 'node:crypto'
import { lstatSync, readdirSync, readFileSync, writeFileSync, mkdirSync, renameSync, mkdtempSync, rmSync } from 'node:fs'
import { join } from 'node:path'
import assert from 'node:assert/strict'

const cab = Buffer.from('SEAM-LAB-GCM-01\n')
const max = 34_000_000
const hash = buf => createHash('sha256').update(buf).digest('hex')
const nome = /^(?:copia\.json|[0-9a-f]{64}(?:\.json)?)$/
const valido = s => typeof s === 'string' && /^[a-f0-9]{64}$/.test(s)
const limite = (b,n) => assert(b.length > 0 && b.length <= n)
function conferir(registros, selo) {
  assert(valido(selo))
  assert(registros.size >= 30 && registros.size <= 50)
  for (const [id, b] of registros) {
    assert(nome.test(id))
    limite(b,4_000_000)
    assert.equal(hash(b),id === 'copia.json' ? selo : id.slice(0,64))
  }
  const inventario = registros.get('copia.json')
  limite(inventario,1_000_000)
  const v = JSON.parse(inventario)
  assert.equal(v.m.soma,311605)
  assert.equal(v.m.dias.length,22)
  assert.equal(v.versoes.length,26)
  return registros
}
export function preparar(pasta, selo) {
  assert(lstatSync(pasta).isDirectory())
  const nomes = readdirSync(pasta).sort()
  assert(nomes.length<=50)
  let soma=0
  const itens = new Map(nomes.map(id=>{
    assert(nome.test(id))
    const f=join(pasta,id), st=lstatSync(f)
    soma+=st.size
    assert(st.isFile() && st.size<=4_000_000 && soma<=max)
    return [id,readFileSync(f)]
  }))
  const blocos = []
  for(const [id,b] of conferir(itens,selo)){
    const indice=Buffer.from(id)
    const prefixo=Buffer.alloc(5)
    prefixo.writeUInt8(indice.length)
    prefixo.writeUInt32BE(b.length,1)
    blocos.push(prefixo,indice,b)
  }
  const buf=Buffer.concat(blocos)
  limite(buf,max-64)
  return buf
}
export function cifrar(buf,material) {
  const iv = randomBytes(12)
  const motor = createCipheriv('aes-256-gcm',material,iv,{authTagLength:16})
  motor.setAAD(cab)
  return Buffer.concat([cab,iv,motor.update(buf),motor.final(),motor.getAuthTag()])
}
function autenticar(objeto,material){
  limite(objeto,max)
  const ini=cab.length
  assert(objeto.length>ini+28 && objeto.subarray(0,ini).equals(cab))
  const motor=createDecipheriv('aes-256-gcm',material,objeto.subarray(ini,ini+12),{authTagLength:16})
  motor.setAAD(cab)
  motor.setAuthTag(objeto.subarray(-16))
  return Buffer.concat([motor.update(objeto.subarray(ini+12,-16)),motor.final()])
}
function ler(buf,selo) {
  const itens=new Map()
  let i=0
  while(i<buf.length){
    const tam=buf.readUInt8(i), n=buf.readUInt32BE(i+1)
    i+=5
    assert(i+tam+n<=buf.length && [10,64,69].includes(tam))
    const id=buf.toString('latin1',i,i+tam)
    i+=tam
    assert(nome.test(id) && !itens.has(id) && itens.size<50)
    itens.set(id,buf.subarray(i,i+n))
    i+=n
  }
  return conferir(itens,selo)
}
export function restaurar(objeto,material,selo,destino){
  const itens=ler(autenticar(objeto,material),selo)
  // A pasta final deve ser nova. Uma falha de escrita não expõe uma cópia parcial.
  mkdirSync(destino,{mode:0o700})
  const tmp=mkdtempSync(join(destino,'em-preparo-'))
  try {
    for(const [id, b] of itens) writeFileSync(join(tmp,id),b,{mode:0o600,flag:'wx'})
    renameSync(tmp,join(destino,'validado'))
  }finally{rmSync(tmp,{recursive:true,force:true})}
  return {objetos:itens.size,bytes:[...itens.values()].reduce((n,b)=>n+b.length,0),cifrados:objeto.length,sha256:hash(objeto)}
}
export function testar(objeto,material,selo){
  const antes=autenticar(objeto,material)
  const itens=ler(antes,selo)
  const alterar=(b,i)=>{const c=Buffer.from(b);c[i]^=1;return c}
  const casos={cabecalho:alterar(objeto,1),nonce:alterar(objeto,cab.length),
    conteudo:alterar(objeto,objeto.length>>1),etiqueta:alterar(objeto,objeto.length-1),
    truncado:objeto.subarray(0,-1),extra:Buffer.concat([objeto,Buffer.from([0])])}
  for(const c of Object.values(casos)) assert.throws(()=>autenticar(c,material))
  assert.throws(()=>autenticar(objeto,alterar(material,0)))
  assert.throws(()=>ler(antes,(selo[0]==='0'?'1':'0')+selo.slice(1)))
  assert.throws(()=>ler(alterar(antes,antes.length-1),selo))
  assert.throws(()=>ler(Buffer.concat([antes,antes.subarray(0,5+antes[0]+antes.readUInt32BE(1))]),selo))
  assert.throws(()=>ler(alterar(antes,5),selo))
  assert(!objeto.includes('copia.json') && !objeto.includes(selo) && !objeto.includes(itens.get('copia.json')))
  assert(!cifrar(antes,material).equals(objeto))
  console.log('11 controles de falha passaram. Segunda cifra distinta. Inventário protegido.')
}

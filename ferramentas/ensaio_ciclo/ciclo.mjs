// Ciclo de uso único. As validades de leitura e escrita são externas à cifra.
import { createHash } from 'node:crypto'
import { appendFileSync, existsSync } from 'node:fs'
import { join } from 'node:path'
import assert from 'node:assert/strict'
import { preparar, cifrar, testar, restaurar } from '../ensaio_cifra/arquivo.mjs'

const sha = b => createHash('sha256').update(b).digest('hex')
const hex = s => typeof s === 'string' && /^[a-f0-9]{64}$/.test(s)
const permitido = n => Number.isSafeInteger(n) && n >= 25_000_000 && n <= 34_000_000
let fase = 'início'
function exigir(condicao, etapa) {
  fase = etapa
  assert(condicao)
}
function parametro(nome) {
  const valor = process.env[nome]
  delete process.env[nome]
  return valor
}
function destino() {
  fase='conferir o destino privado'
  const u=new URL(parametro('ENDERECO'))
  assert(u.protocol==='https:' && !u.port && !u.username && !u.password && u.search && !u.hash)
  assert(/^lab-ciclo-[0-9]{19}\.t3\.tigrisfiles\.io$/.test(u.hostname))
  assert(u.pathname==='/ciclo.gcm' && sha(u.origin+u.pathname)===process.env.ALVO)
  return u
}
async function pedido(url,opcoes={}){
  return fetch(url,{redirect:'error',signal:AbortSignal.timeout(90000),...opcoes})
}
async function enviar(url, corpo) {
  fase='gravar com proteção contra sobrescrita'
  const r=await pedido(url,{method:'PUT',body:corpo,headers:{
    'Content-Type':'application/octet-stream','Cache-Control':'private, no-store',
    'If-None-Match':'*'
  }})
  await r.body?.cancel()
  return r.status
}
async function criar(u,material,selo,base){
  fase='conferir inventário de origem'
  const bytes=preparar(join(base,'envio'),selo)
  const corpo=cifrar(bytes,material)
  assert(permitido(corpo.length))
  testar(corpo,material,selo)
  const gravacao=await enviar(u,corpo)
  console.log('Primeira gravação',gravacao)
  assert([200,201,204].includes(gravacao))
  // Repetir exatamente os mesmos bytes, sem arriscar a integridade da única cópia.
  const repetida=await enviar(u,corpo)
  console.log('Repetição condicional',repetida)
  exigir([409,412].includes(repetida),'rejeitar repetição')
  appendFileSync(process.env.GITHUB_OUTPUT,
    'claro='+sha(bytes)+'\ncifra='+sha(corpo)+'\ntamanho='+corpo.length+'\n')
  console.log('ENVIO_OK',JSON.stringify({cifrados:corpo.length,sha256:sha(corpo)}))
}
async function receber(u,material,selo,base){
  const n=Number(process.env.TAMANHO)
  exigir(permitido(n)&&hex(process.env.CIFRA)&&hex(process.env.CLARO),'receber conferências da origem')
  for(const nome of ['envio','privado','laboratorio-origem','isolado'])assert(!existsSync(join(base,nome)))
  fase='barrar acesso anônimo'
  const sem=await pedido(u.origin+u.pathname)
  await sem.body?.cancel()
  console.log('Leitura sem autorização',sem.status)
  assert.equal(sem.status,403)
  fase='ler diretamente do Tigris'
  const r=await pedido(u,{headers:{'Accept-Encoding':'identity'}})
  console.log('Leitura autorizada',r.status)
  assert.equal(r.status,200)
  assert.equal(Number(r.headers.get('content-length')),n)
  const blocos=[]
  let total=0
  for await(const parte of r.body){total+=parte.length;assert(total<=n);blocos.push(parte)}
  const corpo=Buffer.concat(blocos)
  exigir(total===n && sha(corpo)===process.env.CIFRA,'validar cifra de ponta a ponta')
  fase='autenticar e conferir objetos'
  testar(corpo,material,selo)
  const pasta=join(base,'isolado')
  const res=restaurar(corpo,material,selo,pasta)
  assert.equal(sha(preparar(join(pasta,'validado'),selo)),process.env.CLARO)
  console.log('ABERTURA_OK',JSON.stringify(res))
}
async function executar(){
  const acao=process.argv[2]
  const u=destino()
  const selo=process.env.PACOTE
  const acesso=parametro('ABERTURA')
  exigir(hex(selo)&&/^[A-Za-z0-9_-]{43}$/.test(acesso),'configuração do ensaio')
  const material=Buffer.from(acesso,'base64url')
  const base=process.env.RUNNER_TEMP
  try {
    assert.equal(material.length,32)
    if(acao==='enviar') await criar(u,material,selo,base)
    else if(acao==='receber') await receber(u,material,selo,base)
    else throw Error('Ação desconhecida')
  } finally { material.fill(0) }
}
executar().catch(()=>{
  // Não registrar erros de rede que possam incluir dados de acesso.
  console.error('Ciclo interrompido ao executar a etapa de '+fase+'.')
  process.exitCode=1
})

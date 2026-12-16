// Somente a cópia sintética do laboratório. Não aceita endereços arbitrários,
// redirecionamentos, uma versão diferente da massa de teste ou acesso sem assinatura.
import { createHash } from 'node:crypto'
import { preparar,restaurar,testar } from './arquivo.mjs'
import assert from 'node:assert/strict'
import { join } from 'node:path'
const sha=b=>createHash('sha256').update(b).digest('hex')
const inventario='93a57159204ba5c5ce81a9169cf44e27c942c041f87fe5ec42394e24f0052e7b'
const amostra='9941285494607fe158eedddc066c1737268297b890dd2a371a4f28e14c47687e'
const tamanho=29539936
async function ler(url,status){
  const r=await fetch(url,{redirect:'error',signal:AbortSignal.timeout(65000),headers:{'Accept-Encoding':'identity'}})
  assert.equal(r.status,status)
  if(status===403){await r.body?.cancel();return}
  assert.equal(Number(r.headers.get('content-length')),tamanho)
  const blocos=[]
  let total=0
  for await (const b of r.body){total+=b.length;assert(total<=tamanho);blocos.push(b)}
  assert.equal(total,tamanho)
  return Buffer.concat(blocos)
}
async function main(){
  const u=new URL(process.env.LEITURA)
  delete process.env.LEITURA
  const [fragmento,digest,...sobra]=u.hash.slice(1).split('.')
  u.hash=''
  assert(!sobra.length && /^[a-f0-9]{64}$/.test(digest) && /^[a-zA-Z0-9_-]{43}$/.test(fragmento))
  const material=Buffer.from(fragmento,'base64url')
  try {
    assert(u.protocol==='https:' && !u.port && !u.username && !u.password && u.search)
    // Endereço exato fixado fora do pacote. Nenhum parâmetro assinado vai ao Git.
    assert.equal(sha(u.origin+u.pathname),'f0134be8d3e8a8ed708d800ca346ee1c2dc332c57a5409f266ba01bccff0e609')
    await ler(u.origin+u.pathname,403)
    console.log('Tigris privado. Acesso anônimo recusado com 403.')
    const b=await ler(u,200)
    assert.equal(sha(b),digest)
    console.log('Leitura HTTPS direta do Tigris confirmada e SHA-256 validado.')
    testar(b,material,inventario)
    const pasta=join(process.env.RUNNER_TEMP,'isolado')
    const res=restaurar(b,material,inventario,pasta)
    assert.equal(sha(preparar(join(pasta,'validado'),inventario)),amostra)
    console.log('CIFRA_VALIDADA',JSON.stringify(res))
  }finally{ material.fill(0) }
}
// URLs assinadas e fragmentos nunca vão para os registros, inclusive em caso de erro.
main().catch(()=>{console.error('A validação do pacote privado falhou. Recuperação cancelada.');process.exitCode=1})

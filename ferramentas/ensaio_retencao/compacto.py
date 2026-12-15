from recuperar import *
from fluxo import ler_remarcacoes,testes_acesso
from montar import Cofre
def executar():
    pasta=Path('/privado/copia')
    m=ler_manifesto(pasta,sys.argv[1])
    assert sha((pasta/'origem.dump').read_bytes())==m['origem']
    med={}
    with cluster():
        with medir_banco(D,med,'restauracao'):
            restaurar_pg(pasta,'origem.dump',D)
            sql('analyze;select _validar_aberta();select _conferir_historico();')
        conferir(m,D,True)
        testes_acesso()
        with api('anon') as leitor:
            a,t=ler_remarcacoes(leitor)
        med['tamanhos']=perfil(D)
        med['leitura_ms']=t
        med['status']='ok'
        log('compacto',metrica=med,tabelas=len(m['assinaturas']),mercado=len(m['mercado']),linhas=m['soma'],datas=len(m['dias']))
if __name__=='__main__':executar()

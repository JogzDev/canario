"""Geração sintética. Neste processo não há cliente de produção."""
from banco import *
import fluxo,shutil,stat
from montar import Cofre
PASTA=Path('/privado/copia')
def dump(db,f,*args):
    assert db in (D,C)
    subprocess.run([PG/'pg_dump','-Fc','-Z','2','-h',B,'-p','54611','-U','lab','-d',db,'--no-owner','-f',PASTA/f,*args],env=ENV,check=True)
if __name__=='__main__':
    assert not PASTA.exists()
    PASTA.mkdir(mode=0o700)
    with cluster():
        fluxo.rodar()
        assert sql("select count(*) from snapshots")=='311605'
        dump(D,'origem.dump')
        dump(C,'anterior.dump','--schema-only')
        shutil.copytree(B/'objetos',PASTA/'objetos')
        print('dumps salvos',tamanho(),sql("select pg_database_size(current_database())",C))
        from guardar import extrair
        extrair(PASTA)
    print('fim da origem')

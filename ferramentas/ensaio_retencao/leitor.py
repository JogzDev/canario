import os
class Leitor:
    def __init__(self,pasta):
        self.pasta=pasta
        self.privado=(pasta.is_dir() and not pasta.is_symlink() and pasta.stat().st_uid==os.getuid() and not pasta.stat().st_mode & 0o077)
    def caminho(self,k):
        p=self.pasta/k
        assert p.parent.parent==self.pasta and p.parent.name in ('v1','v2')
        assert not p.parent.is_symlink() and not p.is_symlink()
        return p
    def existe(self,k):return self.caminho(k).is_file()
    def ler(self,k):return self.caminho(k).read_bytes()

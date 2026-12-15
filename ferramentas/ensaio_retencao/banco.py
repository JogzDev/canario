"""PostgreSQL e PostgREST descartáveis. Apenas sockets Unix em pasta privada."""
import contextlib, hashlib, http.client, json, os, pathlib, socket, subprocess, tempfile, time
from urllib.parse import urlencode
from pathlib import Path

P = Path(__file__).resolve().parent
PG = Path(os.environ['PG_BIN'])
D = 'labretapiensaio'
C = 'labretapicontrole'
V = 'labretapivolta'
TEMP = tempfile.TemporaryDirectory(prefix='dd3-', dir='/tmp')
B = Path(TEMP.name)
ENV = dict(LC_ALL='C', TZ='UTC', PATH='/usr/local/bin:/usr/bin:/bin',
           PGOPTIONS='-c work_mem=64MB -c jit=off -c client_min_messages=warning -c statement_timeout=300000')
def ler(n): return (P/(n+'.sql')).read_text()
def sha(b): return hashlib.sha256(b).hexdigest()
def log(nome, **dados):
    print('ENSAIO '+json.dumps(dict(teste=nome, **dados), ensure_ascii=False, sort_keys=True),flush=True)
def cmd(db):
    assert db in (D,C,V,'postgres')
    return [PG/'psql','-XAtq','-U','lab','-h',B,'-p','54611','-d',db,'-v','ON_ERROR_STOP=1']
def sql(s, db=D):
    r = subprocess.run(cmd(db), input=s.encode(),env=ENV,capture_output=True)
    if r.returncode:
        raise RuntimeError(r.stderr.decode()[:540])
    return r.stdout.decode().strip()
def negar(s, erro, db=D):
    try: sql(s,db)
    except RuntimeError as e:
        if erro not in str(e):raise
    else:raise AssertionError('Era esperada a recusa: '+erro)
@contextlib.contextmanager
def cluster():
    if not __debug__: raise RuntimeError('Ative as verificações de Python')
    pasta = B/'pg'
    subprocess.run([PG/'initdb','-D',pasta,'-U','lab','-A','trust','--no-locale','-E','UTF8'],check=True,env=ENV,stdout=subprocess.DEVNULL)
    op = f"-k {B} -h '' -p 54611 -c listen_addresses='' -c max_parallel_workers_per_gather=0 -c shared_buffers=128MB -c autovacuum=off -c timezone=UTC"
    ctl=[PG/'pg_ctl','-D',pasta,'-w']
    subprocess.run(ctl+['-l',B/'postgres.log','-o',op,'start'],check=True,env=ENV)
    try:
        assert sql("select current_user,inet_server_addr() is null,current_setting('data_directory'),current_setting('server_version_num')::int/10000",'postgres')==f'lab|t|{pasta}|17'
        sql(f"""create role anon nologin; create role authenticated nologin;
        create role service_role nologin bypassrls;create role cliente login noinherit;
        grant anon,authenticated,service_role to cliente;create database {D};create database {V};""",'postgres')
        yield
    finally:
        subprocess.run(ctl+['-m','fast','stop'],check=True,env=ENV)
        TEMP.cleanup()
def tamanho():return int(sql("select pg_database_size(current_database())"))
@contextlib.contextmanager
def medir(nome, abertura):
    inicio=tamanho()
    with (B/'amostras').open('wb') as saida:
        proc=subprocess.Popen(cmd(D),env=ENV,stdin=subprocess.PIPE,stdout=saida)
        proc.stdin.write(b"select extract(epoch from clock_timestamp()),pg_database_size(current_database());\n\\watch 0.06\n")
        proc.stdin.flush()
        try:yield
        finally:
            proc.terminate()
            proc.wait(5)
            proc.stdin.close()
    a=[l.split('|') for l in (B/'amostras').read_text().splitlines() if '|' in l]
    assert a
    fim=tamanho()
    pico=max([inicio,fim]+[int(x[1]) for x in a])
    intervalo=max([float(y[0])-float(x[0]) for x,y in zip(a,a[1:])] or [0])
    log(nome,inicio=inicio,pico=pico,fim=fim,amostras=len(a),intervalo=round(intervalo,4),
        fixo=pico+163742850,adicional=pico+170181762,ajustado=pico+379558709-abertura,
        fim_ajustado=fim+379558709-abertura)
    assert max(pico+170181762,pico+379558709-abertura)<=415000000,'limite de 415 MB'
class Cliente(http.client.HTTPConnection):
    def connect(self):
        self.sock=socket.socket(socket.AF_UNIX,socket.SOCK_STREAM)
        self.sock.settimeout(100)
        self.sock.connect(str(self.caminho))
class API:
    def __init__(self,caminho):self.caminho=caminho; self.bytes=0
    def enviar(self,metodo,rota,dados=None,esperado=(200,201,204)):
        con=Cliente('localhost')
        con.caminho=self.caminho
        try:
            con.request(metodo,rota, json.dumps(dados,ensure_ascii=False).encode() if dados is not None else None,{'Content-Type':'application/json'})
            r=con.getresponse()
            b=r.read()
            self.bytes+=len(b)
            if r.status not in esperado:raise ValueError((r.status,rota,b[:260]))
            return json.loads(b) if b else None
        finally:con.close()
    def __call__(self,n,dados):return self.enviar('POST','/rpc/'+n,dados)
@contextlib.contextmanager
def api(papel='service_role'):
    assert papel in ('anon','authenticated','service_role')
    sock=B/('api-'+papel)
    if sock.exists():sock.unlink()
    uri='postgresql:///'+D+'?'+urlencode(dict(user='cliente',host=str(B),port=54611))
    env=dict(PGRST_SERVER_UNIX_SOCKET=str(sock),PGRST_SERVER_UNIX_SOCKET_MODE='600',
             PGRST_SERVER_HOST='127.0.0.1',PGRST_DB_URI=uri,PGRST_DB_ANON_ROLE=papel,
             PGRST_DB_SCHEMAS='public',PGRST_DB_POOL='4',PGRST_LOG_LEVEL='error',
             DYLD_LIBRARY_PATH=str(PG.parent/'lib'),PATH=ENV['PATH'])
    proc=subprocess.Popen([os.environ['POSTGREST']],env=env,stdout=subprocess.DEVNULL)
    try:
        for _ in range(150):
            if proc.poll() is not None:raise RuntimeError('PostgREST encerrou')
            if sock.exists():break
            time.sleep(.05)
        assert sock.exists()
        time.sleep(.45)
        yield API(sock)
    finally:
        proc.terminate();proc.wait(8)

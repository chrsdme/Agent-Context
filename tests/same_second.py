# Run by hardening.sh: deterministic ordering of "session start" vs "handoff" inside one wall-clock second.
# The real clock is replaced by a fixed one, so both timestamps go through agent-context's own formatting.
import contextlib, datetime as real, importlib.machinery, importlib.util, io, json, sys, types
from pathlib import Path
ac, repo = sys.argv[1], sys.argv[2]
ld=importlib.machinery.SourceFileLoader('acx',ac); sp=importlib.util.spec_from_loader('acx',ld); m=importlib.util.module_from_spec(sp); ld.exec_module(m)
CLOCK=[None]
class Fixed(real.datetime):
    @classmethod
    def now(cls,tz=None): return CLOCK[0].astimezone(tz) if tz else CLOCK[0].astimezone().replace(tzinfo=None)
m.dt=types.SimpleNamespace(datetime=Fixed,timezone=real.timezone)
def at(second,ms): CLOCK[0]=real.datetime(2026,1,1,12,0,second,ms*1000,tzinfo=real.timezone.utc)
def run(argv,stdin=''):
    a=m.parser().parse_args(argv); out=io.StringIO(); old=sys.stdin; sys.stdin=io.StringIO(stdin)
    try:
        with contextlib.redirect_stdout(out): rc=a.func(a)
    finally: sys.stdin=old
    assert not rc, (argv,rc,out.getvalue())
    return out.getvalue()
def start(sid):
    for ev in ('SessionStart','UserPromptSubmit'):
        run(['hook','--harness','claude'],json.dumps({'hook_event_name':ev,'cwd':repo,'session_id':sid,'source':'startup','prompt':'work'}))
def handoff(sid,wait): return run(['handoff','--repo',repo,'--harness','claude','--session-id',sid,'--objective','o-'+sid,'--next-action','n','--waiting-on',wait])
def make_legacy(sid):  # state saved by an older version: start time cut to the whole second
    p=m.spath(Path(repo).resolve(),'claude',sid); s=json.loads(p.read_text())
    s['started_at']=real.datetime.fromisoformat(s['started_at']).isoformat(timespec='seconds'); p.write_text(json.dumps(s))
def case(name,other_at,start_at,warn,legacy=False):
    Path(repo,'.ai/state/HANDOFF.claude.md').unlink(missing_ok=True)
    at(0,0); start(name+'-other')
    if other_at<=start_at:
        at(*other_at); handoff(name+'-other','W-'+name); at(*start_at); start(name+'-me')
    else:
        at(*start_at); start(name+'-me'); at(*other_at); handoff(name+'-other','W-'+name)
    if legacy: make_legacy(name+'-me')
    at(9,0); out=handoff(name+'-me','MINE')
    got=any(l.startswith('Replaced') for l in out.splitlines())
    print(f"{name}: warning={got} expected={warn}")
    return got==warn
ok=[case('before',(5,300),(5,800),False),        # handoff first, start later, same second
    case('after',(5,800),(5,300),True),          # start first, handoff later, same second
    case('legacy-before',(5,300),(5,800),False,legacy=True),
    case('legacy-next-second',(6,100),(5,800),True,legacy=True)]
sys.exit(0 if all(ok) else 1)

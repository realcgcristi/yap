#!/usr/bin/python3
import array
from contextlib import contextmanager
from copy import deepcopy
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys
import time
import tempfile
import wave

version = '0.5.0'
portable = os.environ.get('YAP_PORTABLE') == '1'
root = Path(os.environ.get('YAP_HOME') or Path.home()/'.local/share/typing-sounds')
prefix = Path(os.environ.get('YAP_PREFIX') or '/usr')
engine = root/'typing' if (root/'typing').is_file() else prefix/'lib/yap/typing'
system_voices = prefix/'share/yap/voices'
config = root/'settings.json'
service = 'typing-sounds.service'
keyboard = next((str(path) for path in sorted(Path('/dev/input/by-path').glob('*-event-kbd'))
                 if os.access(path,os.R_OK)),
                '/dev/input/by-path/platform-i8042-serio-0-event-kbd')

def seed():
    root.mkdir(parents=True,exist_ok=True)
    if not system_voices.is_dir():
        return
    for pack in system_voices.iterdir():
        dest = root/pack.name
        if portable and dest.is_symlink() and dest.readlink()!=pack:
            dest.unlink(missing_ok=True)
        if not pack.is_dir() or dest.exists():
            continue
        try:
            if dest.is_symlink():
                dest.unlink()
            dest.symlink_to(pack)
        except FileExistsError:
            continue

versionOnly = sys.argv[1:] in (['--version'],['-V'],['version'])
if not versionOnly and '--complete' not in sys.argv:
    try:
        seed()
    except OSError:
        pass
boards = {
    'Cherry MX': 'red blue brown black clear silent red-pbt blue-pbt brown-pbt black-pbt',
    'Travel': 'black-travel blue-travel brown-travel cream-travel',
    'Linear': 'alpaca banana-split black-ink red-ink gateron-yellow tealios-v2 turquoise nk-cream cream-ryan matcha-latte',
    'Tactile': 'holy-panda glorious-panda crystal-purple oreo tactile-mix',
    'Clicky': 'box-navy box-white blue-alps clicky-perfect',
    'Classics': 'buckling-spring unicomp topre topre-silent classic kc1000',
    'Boards': 'ajazz-ak680 apex-pro-v2 aula-f75 gravastar-v75 hyperx-blue kailh-saker-mini keychron-dream leobog-hi75-reaper nuphy-raspberry wallhack-k-001 womier-sk75 wooting',
    'More': 'creamy lofi minimal-tick orange-deluxe rosenclick sine-bumps wooden fortnite-keyboard hayyoths-keyboard',
}
touch = ['gateron-red','laptop','leopold','model-f','olivetti','rainy-75','selectric',
         'unicomp','vintage-technics','whitefox']
takes = [[name+'-soft',name if name!='unicomp' else 'unicomp-medium',name+'-hard',name+'-slam']
         for name in touch]
strengths = ['soft','medium','hard','slam']
takes += [[name+'-'+level for level in strengths] for name in ('red','blue','brown','black','topre')]
wide = [name for name in touch if name not in ('olivetti','selectric')] + ['red','blue','brown','black','topre']
wideTakes = [[name+'-wide-'+level for level in strengths if name!='topre' or level!='soft']
             for name in wide]
boards['Release'] = ' '.join(name+'-release' for name in wide)
boards['Spacebars'] = ' '.join(name+'-space' for name in (
    'alpaca','black-ink','blue-alps','box-navy','buckling-spring','holy-panda','nk-cream',
    'red-ink','topre','turquoise','black-abs','black-pbt','blue-abs','blue-pbt',
    'brown-abs','brown-pbt','red-abs','red-pbt'))
styles = ' '.join(boards.values()).split() + [item for row in takes+wideTakes for item in row]
mix = 'animalese villager xp oof boom discord eat goose sans cat bubble osu bonk typewriter balatro bamboo casino dialer duck'.split()
aliases = dict(osy='osu', windows='xp', winxp='xp', roblox='oof', vine='boom',
               vineboom='boom', vibe='boom', minecraft='eat', eating='eat', honk='goose')
commands = 'fav random mix export app pitch release update uninstall test list help doctor bench setup volume bind unbind import mute unmute off shutup shuffle record device quiet stats delete preview layout mouse pack ui tray version'.split()
names = mix + styles + ['bell','win-shuffle','moan']
shapes = {'bindings':dict,'volumes':dict,'imports':list,'favorites':list,
          'apps':dict,'mix':dict,'boards':dict}

def readsettings():
    if not config.exists():
        return {}
    try:
        data = json.loads(config.read_text())
        if not isinstance(data,dict):
            raise ValueError('not an object')
        for name,kind in shapes.items():
            if name in data and not isinstance(data[name],kind):
                raise ValueError(f'{name} should be a {kind.__name__}')
        for name in ('volumes','mix'):
            if name in data:
                minimum = 1 if name=='mix' else 0
                data[name] = {k:v for k,v in data[name].items() if type(v) is int and minimum<=v<=100}
        if len(data.get('mix',{}))>4:
            data.pop('mix')
        for name in ('favorites','imports'):
            if name in data:
                data[name] = list(dict.fromkeys(x for x in data[name] if isinstance(x,str)))
        for name in ('mouse_device','layout','variant','release'):
            if name in data and (not isinstance(data[name],str) or '\0' in data[name]):
                data.pop(name)
        for name in ('quiet','mouse'):
            if name in data and not isinstance(data[name],bool):
                data.pop(name)
        pitch = data.get('pitch',1)
        if type(pitch) not in (float,int) or not .5<=pitch<=2:
            data.pop('pitch')
        if 'stats' in data:
            stats = data['stats']
            data['stats'] = {k:v for k,v in stats.items() if type(v) is int and v>=0} if isinstance(stats,dict) else {}
        return data
    except (OSError,ValueError) as error:
        broken = config.with_name(config.name+'.broken')
        count = 1
        while broken.exists():
            count += 1
            broken = config.with_name(f'{config.name}.broken-{count}')
        try:
            config.replace(broken)
        except OSError:
            broken = config
        print(f'settings.json was unreadable ({error}), moved it to {broken.name}',file=sys.stderr)
        return {}

settings = {} if versionOnly else readsettings()
try:
    mode = (root/'voice').read_text().strip().split('=')[-1]
except (OSError,UnicodeDecodeError):
    mode = None
bindings = settings.setdefault('bindings',{})
volumes = settings.setdefault('volumes',{})
custom = settings.setdefault('imports',[])
custom = [name for name in custom if name not in names and re.fullmatch(r'[a-z0-9][a-z0-9-]{0,59}',name)]
settings['imports'] = custom
names += custom
favorites = settings.setdefault('favorites',[])
apps = settings.setdefault('apps',{})
primary = [name for group,items in boards.items() if group not in ('Release','Spacebars')
           for name in items.split() if not name.endswith(('-pbt','-travel'))]
primary += [name for name in touch if name not in primary]
variants = [name for name in styles if name not in primary]
for code,pack in list(bindings.items()):
    if not (re.fullmatch(r'[0-9]{1,3}',code) and 0 < int(code) <= 767) or pack not in names:
        bindings.pop(code)
for app,pack in list(apps.items()):
    if pack not in names:
        apps.pop(app)
for layer in list(settings.get('mix',{})):
    if layer not in names:
        settings['mix'].pop(layer)

def require(condition, message):
    if not condition:
        sys.exit(message)

def here_bin():
    raw = sys.argv[0]
    found = shutil.which(raw) if not Path(raw).is_absolute() else raw
    return Path(found or raw).resolve()

def packaged():
    return here_bin().is_relative_to(prefix.resolve())

def shelf(name):
    return 0 < len(list((root/name).glob('*.wav'))) <= 256

def fallback():
    preferred = ['red','animalese','villager','gateron-red']
    return next((name for name in preferred+primary+names if shelf(name)),None)

if not versionOnly and mode not in names and mode not in ('mix','shuffle'):
    mode = fallback() or 'red'

def sound(arg):
    arg = arg.lower().removeprefix('cherry-mx-').removeprefix('mx-')
    name = aliases.get(arg,arg)
    require(name in names, 'unknown sound, see yap list')
    return name

def system(*args):
    if args==('restart',):
        # manual pack changes can exhaust systemd's crash limit
        subprocess.run(['systemctl','--user','reset-failed',service],stderr=subprocess.DEVNULL)
    return subprocess.run(['systemctl','--user',*args,service],check=True)

def active():
    if portable:
        return False
    return subprocess.run(['systemctl','--user','is-active','--quiet',service]).returncode == 0

def control(*frames):
    import stat
    pipe = root/'control'
    if not active() or not pipe.exists():
        return False
    try:
        handle = os.open(pipe,os.O_WRONLY|os.O_NONBLOCK|os.O_CLOEXEC|os.O_NOFOLLOW)
        if not stat.S_ISFIFO(os.fstat(handle).st_mode):
            os.close(handle)
            return False
    except OSError:
        return False
    try:
        os.write(handle,bytes(frames))
        return True
    except OSError:
        return False
    finally:
        os.close(handle)

previous = deepcopy(settings)

def merged():
    data = readsettings()
    for name in previous.keys()-settings.keys():
        data.pop(name,None)
    for name,value in settings.items():
        old = previous.get(name)
        if value==old:
            continue
        if name in ('bindings','volumes','apps','boards'):
            old = old or {}
            current = data.setdefault(name,{})
            for key in old.keys()-value.keys():
                current.pop(key,None)
            current.update({k:v for k,v in value.items() if old.get(k)!=v})
        elif name in ('imports','favorites'):
            current = data.get(name,[])
            data[name] = [item for item in current if item not in old or item in value]
            data[name].extend(item for item in value if item not in old and item not in current)
        else:
            data[name] = value
    return data

def write(path,text):
    with tempfile.NamedTemporaryFile(mode='w',dir=root,delete=False) as out:
        tmp = Path(out.name)
        try:
            out.write(text)
            out.flush()
            tmp.replace(path)
        finally:
            tmp.unlink(missing_ok=True)

def save(restart=True):
    import fcntl
    global previous
    with (root/'settings.lock').open('a') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX)
        write(config,json.dumps(merged(),indent=2)+'\n')
        previous = deepcopy(settings)
    if restart and active():
        system('restart')

def key(name):
    name = dict(esc='esc',returnkey='enter',spacebar='space',ctrl='leftctrl',
                shift='leftshift',alt='leftalt',bksp='backspace',delkey='delete').get(name,name)
    header = Path('/usr/include/linux/input-event-codes.h')
    require(header.exists(),'install linux-api-headers to rebind keys')
    header = header.read_text()
    codes = dict(re.findall(r'^#define\s+KEY_(\w+)\s+(\d+)\s*$',header,re.M))
    code = codes.get(name.upper().removeprefix('KEY_'))
    require(code and 0 < int(code) <= 767,'unknown key, use a Linux key name like enter, a, space or f1')
    return code

def plan(chosen=None):
    pack = chosen or mode
    layers = dict(settings.get('mix',{})) if pack=='mix' else {}
    if pack=='shuffle':
        main = [name for name in mix if shelf(name)] or [name for name in primary if shelf(name)]
        if not main:
            main = [name for name in names if name!='moan' and shelf(name)][:255]
        require(main,'no sounds available for shuffle')
    elif pack=='mix':
        main = list(layers)
    else:
        main = [sound(pack)]
    env = {k:v for k,v in os.environ.items() if not k.startswith('YAP_')}
    env['YAP_PITCH'] = str(settings.get('pitch',1))
    pipe = root/'control'
    if not pipe.exists():
        try:
            os.mkfifo(pipe,0o600)
        except OSError:
            pass
    if pipe.exists():
        env['YAP_CTL'] = str(pipe)
    if chosen:
        env['YAP_PREVIEW'] = '1'
    else:
        env['YAP_VOLUME'] = str(volumes.get('master',100))
        if settings.get('quiet'):
            env['YAP_QUIET'] = '1'
        env['YAP_STATS'] = str(root/'count')
    mapping = {} if chosen else bindings.copy()
    if pack == 'typewriter' and shelf('bell'):
        mapping.setdefault('28','bell')
    rules = {} if chosen else apps
    if not chosen:
        for code,name in list(mapping.items()):
            if not shelf(name):
                mapping.pop(code)
        for app,name in list(rules.items()):
            if not shelf(name):
                rules.pop(app)
        dropped = [name for name in layers if not shelf(name)]
        for name in dropped:
            layers.pop(name)
        main = [name for name in main if shelf(name)]
        if main:
            for name in dropped:
                print(f'{name} is gone, dropping it from the mix',file=sys.stderr)
        else:
            rescue = fallback()
            require(rescue,'no sound packs installed, reinstall yap-typing or run yap update <source folder>')
            print(f'{pack} is gone, falling back to {rescue}',file=sys.stderr)
            main = [rescue]
            layers = {}
    if layers:
        env['YAP_MIX'] = ','.join(str(layers[name]/100) for name in main)
    bank = list(dict.fromkeys(main+list(mapping.values())+list(rules.values())))
    if rules:
        env['YAP_APPS'] = '1'
    if settings.get('mouse') and not chosen and (root/'mouse').is_dir():
        bank.append('mouse')
        env['YAP_MOUSE'] = settings.get('mouse_device') or 'auto'
    boards = {key:value for key,value in settings.get('boards',{}).items()
              if value in names and shelf(value) and
              re.fullmatch(r'[0-9a-f]{4}:[0-9a-f]{4}(:[0-9a-zA-Z._-]{1,63})?',key)}
    if not chosen:
        for name in boards.values():
            if name not in bank:
                bank.append(name)
    release = settings.get('release')
    if release and not chosen and (release=='on' or release in names):
        if release=='on':
            release = next((name+'-release' for name in sorted(wide,key=len,reverse=True)
                            if pack==name or pack.startswith(name+'-')),'leopold-release')
        if shelf(release):
            bank.append(release)
            env['YAP_RELEASE'] = '1'
    require(len(bank)<=255,'too many simultaneous packs')
    if 'mouse' in bank and env.get('YAP_MOUSE'):
        env['YAP_MOUSEPACK'] = str(bank.index('mouse')+1)
    letters = keymap()
    if letters:
        env['YAP_MAP'] = ','.join(f'{code}={letter}' for code,letter in sorted(letters.items()))
    if boards and not chosen:
        env['YAP_DEVICEPACK'] = ','.join(f'{key}={bank.index(value)+1}' for key,value in boards.items())
    for name in bank:
        require(re.fullmatch(r'[a-z0-9][a-z0-9-]{0,59}',name),f'bad pack name: {name}')
    specs = []
    for name in bank:
        n = len(list((root/name).glob('*.wav')))
        require(0 < n <= 256, f'missing or oversized pack: {name}')
        meta = manifest(name,n)
        gain = {'animalese':.27,'villager':.17,'moan':.14}.get(name,.2)
        gain *= meta['gain']*volumes.get(name,100)/100
        if chosen:
            gain *= volumes.get('master',100)/100
        keyed = meta['keyed'] and n >= 26
        codes = ','.join(k for k,v in mapping.items() if v == name)
        specs.append(f'{name}:{n}:{gain}:{int(keyed)}:{codes}')
    return [str(engine),str(len(main)),*specs],env,{k:bank.index(v)+1 for k,v in rules.items()}

def watch(send):
    import select
    env = dict(os.environ,LC_ALL='C')
    state = None
    def query(*args):
        return subprocess.check_output(['pactl',*args],env=env,stderr=subprocess.DEVNULL,timeout=3)
    def refresh():
        nonlocal state
        muted = b'yes' in query('get-sink-mute','@DEFAULT_SINK@')
        now = muted or b'Corked: no' in query('list','source-outputs')
        if now != state:
            state = now
            send(254 if now else 253)
    while True:
        try:
            with subprocess.Popen(['pactl','subscribe'],env=env,stdout=subprocess.PIPE) as events:
                try:
                    refresh()
                    while events.poll() is None:
                        ready,_,_ = select.select([events.stdout],[],[],5)
                        if ready:
                            batch = os.read(events.stdout.fileno(),65536)
                            if not batch:
                                break
                            if not re.search(rb' on (sink |source-output |server )',batch):
                                continue
                        refresh()
                finally:
                    events.terminate()
        except (OSError,subprocess.SubprocessError):
            pass
        time.sleep(2)

def session():
    try:
        import dbus.service
        from dbus.mainloop.glib import DBusGMainLoop
        from gi.repository import GLib
    except ImportError:
        raise RuntimeError('install python-dbus and python-gobject for per-app sounds')
    DBusGMainLoop(set_as_default=True)
    try:
        return dbus.SessionBus()
    except dbus.DBusException as error:
        raise RuntimeError('per-app sounds need a session bus') from error

def desktop():
    try:
        bus = session()
    except RuntimeError as error:
        return str(error)
    import dbus
    try:
        if bus.name_has_owner('org.kde.KWin'):
            return ''
    except dbus.DBusException:
        pass
    return 'per-app sounds need KWin'

def play():
    os.chdir(root)
    argv,env,rules = plan()
    if rules:
        try:
            bus = session()
        except RuntimeError as error:
            print(error,file=sys.stderr)
            rules = {}
    if not rules and 'YAP_QUIET' not in env:
        os.execve(argv[0],argv,env)
    import signal
    import threading
    try:
        from gi.repository import GLib
    except ImportError:
        sys.exit('install python-gobject for quiet mode and per-app sounds')
    loop = GLib.MainLoop()
    api = None
    with subprocess.Popen(argv,env=env,stdin=subprocess.PIPE,bufsize=0) as player:
        writing = threading.Lock()
        def send(*values):
            try:
                with writing:
                    player.stdin.write(bytes(values))
            except (BrokenPipeError,ValueError):
                pass
        try:
            if rules:
                import dbus.service
                script = root/'focus.js'
                script.write_text('const rules = '+json.dumps(rules)+';\n'+"""
function focus() {
    const w = workspace.activeWindow;
    const id = w && (rules[String(w.resourceClass).toLowerCase()] ||
        rules[String(w.desktopFileName).toLowerCase()]);
    callDBus("org.yap.Player", "/yap", "org.yap.Player", "Focus", String(id || 0));
}
workspace.windowActivated.connect(focus);
focus();
""")
                class Listener(dbus.service.Object):
                    @dbus.service.method('org.yap.Player',in_signature='s',out_signature='')
                    def Focus(self,value):
                        if value.isdecimal() and int(value)<=255:
                            send(int(value))
                listener = Listener(dbus.service.BusName('org.yap.Player',bus),'/yap')
                def connect(owner):
                    nonlocal api
                    api = None
                    send(0)
                    if not owner:
                        return
                    try:
                        proxy = bus.get_object(owner,'/Scripting',introspect=False)
                        scripting = dbus.Interface(proxy,'org.kde.kwin.Scripting')
                        if scripting.isScriptLoaded('yap-focus'):
                            scripting.unloadScript('yap-focus')
                        sid = scripting.loadScript(str(script),'yap-focus',signature='ss')
                        if sid<0:
                            print('KWin failed to load yap-focus',file=sys.stderr)
                            return
                        api = scripting
                        plugin = bus.get_object(owner,f'/Scripting/Script{sid}')
                        dbus.Interface(plugin,'org.kde.kwin.Script').run()
                    except dbus.DBusException as error:
                        print('per-app sounds unavailable:',error,file=sys.stderr)
                watcher = bus.watch_name_owner('org.kde.KWin',connect)
            if 'YAP_QUIET' in env:
                threading.Thread(target=watch,args=(send,),daemon=True).start()
            def alive():
                if player.poll() is None:
                    return True
                loop.quit()
                return False
            GLib.timeout_add_seconds(1,alive)
            try:
                from gi.repository import GLibUnix
                GLibUnix.signal_add(0,signal.SIGTERM,loop.quit)
            except ImportError:
                GLib.unix_signal_add(0,signal.SIGTERM,loop.quit)
            loop.run()
        finally:
            player.terminate()
            if api:
                try:
                    api.unloadScript('yap-focus',timeout=2)
                except dbus.DBusException:
                    pass
        if player.poll() not in (None,0,-signal.SIGTERM):
            sys.exit(1)

def convert(src,dest):
    cmd = ['ffmpeg','-nostdin','-v','error','-xerror','-protocol_whitelist','file,pipe',
           '-i',str(src),'-t','0.65','-af','silenceremove=start_periods=1:start_threshold=-48dB:start_silence=0.001',
           '-ac','1','-ar','22050','-f','s16le','-']
    pcm = array.array('h',subprocess.check_output(cmd,timeout=10))
    peak = max(map(abs,pcm),default=0)
    require(peak>0,f'empty or silent audio: {src.name}')
    scale = 20000/peak
    for i,x in enumerate(pcm):
        pcm[i] = round(x*scale*min(1,i/6,(len(pcm)-1-i)/min(500,len(pcm)/4)))
    require(max(map(abs,pcm))>270,f'clip too short: {src.name}')
    with wave.open(str(dest),'wb') as out:
        out.setparams((1,2,22050,0,'NONE',''))
        out.writeframes(pcm.tobytes())

def ingest(path):
    folder = Path(path).expanduser().resolve()
    require(folder.is_dir(),'expected a directory')
    name = re.sub('[^a-z0-9]+','-',folder.name.lower()).strip('-')
    require(0<len(name)<=60 and not name.startswith(('mx-','cherry-mx-')) and
            name not in names+commands+list(aliases) and not (root/name).exists(),
            'choose a different folder name, this name is invalid or taken')
    files = sorted(f for f in folder.iterdir() if f.is_file() and
                   f.suffix.lower() in '.wav .mp3 .ogg .flac .m4a .aac .opus .aiff'.split())
    require(1<=len(files)<=256,'expected 1 to 256 audio files')
    with tempfile.TemporaryDirectory(dir=root) as tmp:
        for i,f in enumerate(files):
            convert(f,Path(tmp)/f'{i}.wav')
        data = {'name': name, 'title': name.replace('-',' '), 'author': gitusername() or 'anon',
                'license': 'MIT', 'description': f'{name.replace("-"," ")} imported with yap',
                'version': '1.0.0'}
        (Path(tmp)/'pack.json').write_text(json.dumps(data,indent=2)+'\n')
        checked(Path(tmp))
        Path(tmp).rename(root/name)
    custom.append(name)
    names.append(name)
    save()
    print(f'imported {len(files)} clips, select with yap {name}')

def boardkey(node):
    base = Path('/sys/class/input')/node.name/'device'
    try:
        vendor = (base/'id'/'vendor').read_text().strip().lower()
        product = (base/'id'/'product').read_text().strip().lower()
    except OSError:
        return None
    try:
        serial = (base/'uniq').read_text().strip()
    except OSError:
        serial = ''
    key = f'{vendor}:{product}'+(f':{serial}' if serial else '')
    return key.lower() if re.fullmatch(r'[0-9a-f]{4}:[0-9a-f]{4}(:[0-9a-zA-Z._-]{1,63})?',key.lower()) else None

def devicepaths():
    found = []
    links = {path.resolve(): str(path) for path in sorted(Path('/dev/input/by-id').glob('*event-kbd'))} \
        if Path('/dev/input/by-id').is_dir() else {}
    for node in sorted(Path('/dev/input').glob('event*')):
        caps = Path('/sys/class/input')/node.name/'device'/'capabilities'/'key'
        try:
            words = caps.read_text().split()
        except OSError:
            continue
        def held(code):
            word, offset = divmod(code,64)
            index = len(words)-1-word
            return index >= 0 and int(words[index],16) >> offset & 1
        if not all(held(code) for code in (30,48,57)):
            continue
        label = Path('/sys/class/input')/node.name/'device'/'name'
        name = label.read_text().strip() if label.exists() else node.name
        path = links.get(node.resolve(),str(node))
        found.append({'path':path,'node':str(node),'name':name,'key':boardkey(node)})
    return found

def device(*words):
    require(len(words)<=2,'use yap device, yap device <n> <pack>, yap device <n> off or yap device auto')
    found = devicepaths()
    require(found,'no keyboards found under /dev/input')
    boards = settings.setdefault('boards',{})
    if not words:
        for index,item in enumerate(found,1):
            pack = boards.get(item['key'],'-') if item['key'] else '-'
            mark = '*' if pack != '-' else ' '
            print(f"{mark} {index}  {item['name'][:30]:30}  {item['key'] or '-':20}  {pack}")
        print('picked',f'{len(boards)} boards' if boards else 'every keyboard')
        return
    if words[0]=='auto':
        require(len(words)==1,'use yap device auto')
        boards.clear()
        save()
        print('device auto, every keyboard follows the focused pack')
        return
    item = found[int(words[0])-1] if words[0].isdecimal() and 1<=int(words[0])<=len(found) else \
           next((entry for entry in found if words[0] in (entry['path'],entry['node'],entry['key'])),None)
    require(item,'unknown device, run yap device')
    if len(words)==1:
        print(item['path'],item['key'] or '-',boards.get(item['key'],'-'))
        return
    require(item['key'],'that device has no id, cannot bind a pack to it')
    if words[1] in ('off','none','-'):
        boards.pop(item['key'],None)
        save()
        print(item['key'],'default')
        return
    name = sound(words[1])
    require(shelf(name),f'{name} is not installed, see yap list')
    boards[item['key']] = name
    save()
    print(item['key'],name)

def quiet(arg=None):
    if arg is None:
        print('on' if settings.get('quiet') else 'off')
        return
    require(arg in ('on','off'),'use yap quiet on or yap quiet off')
    enabled = arg=='on'
    if enabled:
        require(shutil.which('pactl'),'install libpulse for quiet mode')
        try:
            from gi.repository import GLib
        except ImportError:
            sys.exit('install python-gobject for quiet mode')
    if enabled != bool(settings.get('quiet')):
        settings['quiet'] = enabled
        save()
    print(arg)

def history():
    days = {}
    path = root/'count.days'
    if path.is_file():
        for line in path.read_text().splitlines():
            parts = line.split()
            if len(parts)==2 and parts[1].isdigit() and parts[0].count('-')==2:
                days[parts[0]] = int(parts[1])
    day = root/'count.day'
    if day.is_file():
        parts = day.read_text().split()
        if len(parts)==2 and parts[1].isdigit():
            days[parts[0]] = int(parts[1])
    return days

def stats(arg=None):
    count = root/'count'
    total = 0
    if count.exists():
        try: total = int(count.read_text().strip() or 0)
        except ValueError: total = 0
    if arg == 'reset':
        running = active()
        if running:
            system('stop')
        try:
            for path in (count,root/'count.days',root/'count.day'):
                path.unlink(missing_ok=True)
            settings.pop('stats',None)
            save(False)
        finally:
            if running:
                system('start')
        print('stats reset')
        return
    require(arg in (None,'--json','--graph'),'use yap stats, yap stats --graph, yap stats --json or yap stats reset')
    data = settings.get('stats',{})
    days = history()
    if arg=='--json':
        print(json.dumps({'keystrokes':total,'tests':data.get('tests',0),'best':data.get('best',0),
                          'last':data.get('last',0),'days':days}))
        return
    if arg=='--graph':
        import datetime
        today = datetime.date.today()
        rows = [(today-datetime.timedelta(days=i)).isoformat() for i in range(20,-1,-1)]
        peak = max([days.get(day,0) for day in rows]+[1])
        for day in rows:
            hits = days.get(day,0)
            print(f'{day}  {"#"*round(hits/peak*30):30} {hits}')
        print(f'total {total}   best {data.get("best",0)} wpm   tests {data.get("tests",0)}')
        return
    print(f'keystrokes  {total}')
    print(f'tests       {data.get("tests",0)}')
    print(f'best wpm    {data.get("best",0)}')
    print(f'last wpm    {data.get("last",0)}')

def delete(words):
    global mode
    require(len(words)==1,'use yap delete <name>')
    name = words[0].lower()
    require(re.fullmatch(r'[a-z0-9][a-z0-9-]*',name),'that is not a pack name')
    folder = root/name
    require(name in custom,f'{name} ships with yap, only a pack you installed or recorded can go')
    if folder.is_dir() and not folder.is_symlink():
        shutil.rmtree(folder)
    if name in custom:
        custom.remove(name)
    if name in names:
        names.remove(name)
    if name in favorites:
        favorites.remove(name)
    for code,pack in list(bindings.items()):
        if pack == name:
            bindings.pop(code)
    for app,pack in list(apps.items()):
        if pack == name:
            apps.pop(app)
    for layer in list(settings.get('mix',{})):
        if layer == name:
            settings['mix'].pop(layer)
    if settings.get('release') == name:
        settings.pop('release')
    for key,pack in list(settings.get('boards',{}).items()):
        if pack == name:
            settings['boards'].pop(key)
    current = mode == name
    rescue = fallback()
    if current and rescue:
        mode = rescue
    save(False)
    if current and rescue:
        select()
    elif active():
        system('restart')
    print('deleted',name)

def onsets(samples,rate=22050):
    frame = 64
    count = len(samples)//frame
    if not count:
        return []
    energy = []
    for i in range(count):
        chunk = samples[i*frame:(i+1)*frame]
        energy.append(sum(x*x for x in chunk)/frame)
    peak = max(energy)
    require(peak>0,'the recording is silent')
    floor = sorted(energy)[count//10]
    limit = max(floor*12,peak*.03)
    gap = max(2,int(rate/frame*.035))
    spans = []
    start = None
    held = 0
    for i,value in enumerate(energy):
        if value > limit:
            if start is None:
                start = i
            held = 0
        elif start is not None:
            held += 1
            if held >= gap:
                spans.append((start,i-held+1))
                start = None
    if start is not None:
        spans.append((start,count))
    clips = []
    for first,last in spans:
        begin = max(0,first*frame-frame)
        end = min(len(samples),last*frame+frame)
        if int(rate*.012) <= end-begin <= int(rate*.3):
            clips.append((begin,end))
    return clips

def trim(samples,rate=22050):
    peak = max(map(abs,samples)) or 1
    scale = .75*32767/peak
    fade = max(1,int(rate*.002))
    return array.array('h',(int(x*scale*min(1,i/fade,(len(samples)-1-i)/fade))
                            for i,x in enumerate(samples)))

def capture(seconds,label='type'):
    import time
    tool = 'pw-record' if shutil.which('pw-record') else 'parecord'
    require(shutil.which(tool),'install pipewire or pulseaudio for recording')
    tmp = Path(tempfile.mkdtemp(dir=root))
    try:
        raw = tmp/'take.wav'
        cmd = ([tool,'--rate','22050','--channels','1','--format','s16',str(raw)]
               if tool=='pw-record' else
               [tool,'--rate=22050','--channels=1','--format=s16le','--file-format=wav',str(raw)])
        print(f'recording {seconds:g}s, {label} now')
        recorder = subprocess.Popen(cmd)
        try:
            time.sleep(seconds)
        finally:
            recorder.terminate()
            recorder.wait(timeout=5)
        with wave.open(str(raw)) as take:
            rate = take.getframerate()
            pcm = array.array('h',take.readframes(take.getnframes()))
    finally:
        shutil.rmtree(tmp,ignore_errors=True)
    require(rate==22050,'the recorder ignored the sample rate')
    return [trim(pcm[begin:end],rate) for begin,end in onsets(pcm,rate)]

def alike(left,right):
    step = max(1,min(len(left),len(right))//64)
    a = [max(map(abs,left[i:i+step])) for i in range(0,len(left)-step,step)][:64]
    b = [max(map(abs,right[i:i+step])) for i in range(0,len(right)-step,step)][:64]
    count = min(len(a),len(b))
    if count < 8:
        return False
    dot = sum(a[i]*b[i] for i in range(count))
    first = sum(x*x for x in a[:count])**.5
    second = sum(x*x for x in b[:count])**.5
    return bool(first) and bool(second) and dot/(first*second) > .98

def squeeze(clips,limit=256):
    kept = []
    for clip in clips:
        if not len(clip) or any(alike(clip,old) for old in kept[-6:]):
            continue
        kept.append(clip)
    return kept[:limit]

def record(words):
    global mode
    words = list(words)
    keys = '--keys' in words
    words = [word for word in words if word!='--keys']
    require(words,'use yap record <name> [seconds] [--keys]')
    name = re.sub('[^a-z0-9]+','-',words[0].lower()).strip('-')
    require(0<len(name)<=60 and not name.startswith(('mx-','cherry-mx-')) and
            name not in names+commands+list(aliases) and not (root/name).exists(),
            'pick another name, that one is taken or invalid')
    seconds = 8.0
    if len(words)>1:
        require(re.fullmatch(r'\d+(\.\d+)?',words[1]) and 2<=float(words[1])<=30,'seconds between 2 and 30')
        seconds = float(words[1])
    require(sys.stdin.isatty(),'run yap record in a terminal')
    running = active()
    if running:
        system('stop')
    tmp = Path(tempfile.mkdtemp(dir=root))
    try:
        clips = squeeze(capture(seconds))
        require(len(clips)>=3,f'picked up {len(clips)} distinct keys, record again with more variation')
        special = []
        if keys:
            for label in ('space','enter','backspace'):
                takes = squeeze(capture(3,label),8)
                require(takes,f'nothing usable for {label}, start over')
                special.append(takes[0])
        pack = tmp/name
        pack.mkdir()
        slots = ([clips[slot%len(clips)] for slot in range(26)]+special) if keys else clips
        for slot,clip in enumerate(slots[:256]):
            with wave.open(str(pack/f'{slot}.wav'),'wb') as out:
                out.setparams((1,2,22050,0,'NONE',''))
                out.writeframes(clip.tobytes())
        data = {'name': name, 'title': name.replace('-',' '), 'author': gitusername() or 'anon',
                'license': 'MIT', 'description': f'{name.replace("-"," ")} recorded with yap',
                'version': '1.0.0'}
        if keys:
            data['keyed'] = True
        (pack/'pack.json').write_text(json.dumps(data,indent=2)+'\n')
        checked(pack)
        pack.rename(root/name)
    finally:
        shutil.rmtree(tmp,ignore_errors=True)
        if running and not active():
            system('start')
    custom.append(name)
    names.append(name)
    mode = name
    save(False)
    select()
    print(f'{len(slots)} keys recorded, yap test to hear them')

def doctor(arg=None):
    require(arg in (None,'--json'),'use yap doctor or yap doctor --json')
    node = keyboard
    exists = Path(node).exists()
    readable = os.access(node,os.R_OK)
    fix = 'yap setup, or sudo usermod -aG input $USER and log back in' if exists else \
          'no keyboard at that path, yap device lists the ones that are plugged in'
    checks = {}
    checks['device'] = (readable,node,fix)
    checks['engine'] = (os.access(engine,os.X_OK),str(engine),
                        'reinstall yap-typing with makepkg -si' if packaged() else 'run yap update <source folder>')
    checks['ffmpeg'] = (bool(shutil.which('ffmpeg')),'imports and recording','pacman -S ffmpeg')
    checks['headers'] = (Path('/usr/include/linux/input-event-codes.h').exists(),'key bindings',
                         'pacman -S linux-api-headers')
    graph = bool(shutil.which('pw-cli'))
    if graph:
        try:
            graph = subprocess.run(['pw-cli','info','0'],capture_output=True,text=True,timeout=6).returncode == 0
        except subprocess.SubprocessError:
            graph = False
    checks['pipewire'] = (graph,'audio graph','systemctl --user start pipewire')
    empty = [name for name in names if not list((root/name).glob('*.wav'))]
    checks['packs'] = (not empty,f'{len(names)-len(empty)} of {len(names)}',
                       'reinstall yap-typing with makepkg -si' if packaged() else 'run yap update <source folder>')
    assigned = settings.get('boards',{})
    stale = [key for key,value in assigned.items() if not shelf(value)]
    checks['boards'] = (not stale,f'{len(assigned)-len(stale)} of {len(assigned)}',
                        'yap device <n> <pack> or yap device auto')
    if apps:
        problem = desktop()
        checks['apps'] = (not problem,problem or 'KWin connected',problem)
    if settings.get('quiet'):
        try:
            import gi
            gobject = True
        except ImportError:
            gobject = False
        ready = gobject and bool(shutil.which('pactl'))
        checks['quiet'] = (ready,'quiet mode',
                           'pacman -S python-gobject libpulse')
    fields = {}
    if shutil.which('systemctl'):
        state = subprocess.run(['systemctl','--user','show',service,'-p','ActiveState,UnitFileState,NRestarts,Result'],
                               capture_output=True,text=True)
        fields = dict(line.split('=',1) for line in state.stdout.splitlines() if '=' in line)
    running = fields.get('ActiveState') == 'active'
    enabled = fields.get('UnitFileState') == 'enabled'
    detail = f"{fields.get('ActiveState','missing')}, {fields.get('UnitFileState','missing')}"
    if 'NRestarts' in fields:
        detail += f", automatic restarts {fields['NRestarts']}"
    if fields.get('Result') not in (None,'success'):
        detail += ', '+fields['Result']
    checks['service'] = (running and enabled,detail,'systemctl --user enable --now typing-sounds')
    good = all(ok for ok,_,_ in checks.values())
    if arg == '--json':
        print(json.dumps({'ok':good,'missing':empty,
                          'checks':{name:{'ok':ok,'detail':detail,'fix':fix}
                                    for name,(ok,detail,fix) in checks.items()}}))
        sys.exit(0 if good else 1)
    for name,(ok,detail,fix) in checks.items():
        print('ok  ' if ok else 'FAIL',name,detail,sep='  ')
    for name in empty[:6]:
        print('missing pack',name)
    if len(empty) > 6:
        print(f'and {len(empty)-6} more missing')
    if settings.get('mouse'):
        print('mouse',mousepath() or 'no readable mouse')
    for name,(ok,detail,fix) in checks.items():
        if not ok:
            print('fix ',fix,sep='  ')
    if not running:
        print('last error: journalctl --user -u typing-sounds -n 20')
    sys.exit(0 if good else 1)

def setup(arg=None):
    require(arg is None,'use yap setup')
    found = [item['path'] for item in devicepaths()]
    node = next((path for path in found if os.access(path,os.R_OK)), None) or \
           next((path for path in found), None) or keyboard
    require(bool(node) and Path(node).exists(),'no keyboard to be seen, plug one in and run yap device again')
    if os.access(node,os.R_OK):
        print(f'yap can already read {node}, nothing to do')
        return
    source = next((path for path in (prefix/'share/yap/60-yap-typing.rules',
                                    here_bin().parent/'udev/60-yap-typing.rules') if path.is_file()),None)
    require(source,'this install has no udev rule, copy udev/60-yap-typing.rules from the source folder or reinstall yap-typing')
    rule = '/etc/udev/rules.d/60-yap-typing.rules'
    work = f'install -Dm644 {shlex.quote(str(source))} {rule} && udevadm control --reload && udevadm trigger --subsystem-match=input'
    asroot = [] if os.geteuid() == 0 else ['sudo']
    if asroot:
        require(shutil.which('sudo'),f'as root, run: {work}')
    print('letting your session read the keyboard without joining the input group')
    if subprocess.run([*asroot,'sh','-c',work]).returncode:
        sys.exit(f'stopped, run it yourself: {" ".join(asroot)} sh -c "{work}"')
    for _ in range(20):
        if os.access(node,os.R_OK):
            print(f'ok, {node} is readable now, run yap test')
            return
        time.sleep(.1)
    print('the rule is in place but the device is still locked')
    print(f'log out and back in, or join the input group: sudo usermod -aG input {os.environ.get("USER","$USER")}')
    sys.exit(1)


def bench(arg=None):
    require(arg is None or (arg.isdecimal() and 1 <= int(arg) <= 120),'use yap bench, or yap bench 30')
    require(bool(keyboard) and os.access(keyboard,os.R_OK),'yap cannot read the keyboard yet, run yap setup')
    seconds = int(arg) if arg else 15
    if active():
        print('the service is running, yap mute it first or you will hear both',file=sys.stderr)
    argv,env,_ = plan()
    env = {key:value for key,value in env.items() if key not in ('YAP_QUIET','YAP_STATS','YAP_PREVIEW')}
    handle,path = tempfile.mkstemp(prefix='yap-bench.',suffix='.log')
    os.close(handle)
    env['YAP_BENCH'] = path
    require(engine.is_file() and os.access(engine,os.X_OK),'the engine is missing, reinstall yap-typing or run yap update')
    print(f'type for {seconds} seconds, ctrl-c stops early',flush=True)
    player = subprocess.Popen(argv,cwd=root,env=env,stdout=subprocess.DEVNULL,stderr=subprocess.PIPE)
    try:
        player.wait(timeout=seconds)
    except subprocess.TimeoutExpired:
        pass
    except KeyboardInterrupt:
        print()
    finally:
        player.terminate()
        try:
            player.wait(timeout=3)
        except subprocess.TimeoutExpired:
            player.kill()
    complaint = player.stderr.read().decode('utf-8','replace').strip()
    lines = Path(path).read_text().splitlines()
    Path(path).unlink(missing_ok=True)
    keys = []
    frames = 0
    for line in lines:
        parts = line.split()
        try:
            if len(parts) == 2 and parts[0] == '#':
                frames = int(parts[1])
            elif len(parts) == 3:
                keys.append(tuple(int(item) for item in parts))
        except ValueError:
            continue
    require(keys,f'no keystrokes landed on yap{": " + complaint if complaint else ", run yap doctor"}')

    def spread(values):
        values.sort()
        pick = lambda part: values[min(len(values)-1,int(len(values)*part/100))]
        return pick(50),pick(99)

    seen = spread([(hit-when)/1000 for when,hit,_ in keys])
    heard = spread([(done-when)/1000 for when,_,done in keys])
    print(f'{len(keys)} keys  dispatch p50 {seen[0]:.2f} ms  p99 {seen[1]:.2f} ms')
    print(f'key to render p50 {heard[0]:.2f} ms  p99 {heard[1]:.2f} ms')
    if frames:
        print(f'buffer {frames} frames at 48 khz, {frames/48:.1f} ms, add that for what you hear')


def complete(args):
    options = []
    match args:
        case []:
            options = commands + names
        case ['test']:
            options = choices()+['--text']
        case ['typewriter'] | ['test','typewriter']:
            options = styles
        case ['fav']:
            options = ['add','remove']+choices()
        case ['fav','add']:
            options = choices()
        case ['pack','export'] | ['pack','submit']:
            options = names
        case ['pack','list']:
            options = []
        case ['fav','remove']:
            options = favorites
        case ['delete']:
            options = custom
        case ['device']:
            options = ['auto']+[item['path'] for item in devicepaths()]
        case ['device',_]:
            options = names+['off']
        case ['quiet']:
            options = ['on','off']
        case ['pack']:
            options = ['list','check','export','install','submit']
        case ['layout']:
            options = ['reset','us','fr','de','es','it','pt','br','nl','be','ch','no','dk','se','fi',
                       'pl','cz','sk','hu','ro','bg','gr','tr','ru','ua','il','jp','kr','ca']
        case ['update']:
            options = ['--check','--latest']
        case ['mouse']:
            options = ['on','off','device']
        case ['stats']:
            options = ['reset','--graph','--json']
        case ['bench']:
            options = ['5','15','30']
        case ['list']:
            options = ['variants']
        case ['release']:
            options = ['on','off']+names
        case ['app',_]:
            options = names+['off']
        case ['mix',*pairs] if len(pairs)%2==0:
            options = names
        case ['volume']:
            options = names + ['master']
        case ['bind'] | ['unbind']:
            header = Path('/usr/include/linux/input-event-codes.h')
            options = []
            if header.exists():
                options = [k.lower() for k,v in re.findall(r'^#define[ \t]+KEY_(\w+)[ \t]+(\d+)[ \t]*$',
                                                           header.read_text(),re.M)
                           if 0 < int(v) < 256 and (args[0]=='bind' or v in bindings)]
        case ['bind',_]:
            options = names + ['off']
    for option in sorted(options):
        print(option)

def listing(expanded=False):
    width = min(110,shutil.get_terminal_size().columns)
    color = sys.stdout.isatty() and 'NO_COLOR' not in os.environ and os.getenv('TERM') != 'dumb'

    def paint(text,code):
        return f'\033[{code}m{text}\033[0m' if color else text

    def section(title,hint):
        rule = '─' * max(0,width-len(title)-len(hint)-6)
        print()
        print(paint(title,'1;36'),paint(rule,'2'),paint(hint,'36'))

    def row(label,items):
        import textwrap
        indent = 14 if width >= 55 else 2
        if indent == 2:
            print(paint(label,'1;35'))
        lines = textwrap.wrap('  '.join(items.split()),max(16,width-indent),
                              break_on_hyphens=False,break_long_words=False)
        for i,line in enumerate(lines):
            prefix = paint(f'  {label:<12}','1;35') if not i and indent>2 else ' '*indent
            print(prefix+'  '.join(paint(x,'1;32') if x==mode else x for x in line.split()))

    running = active()
    state = paint('● playing','32') if running else paint('○ stopped','33')
    level = volumes.get('master',100)
    meter = '━' * (level//10) + '─' * (10-level//10)
    print(paint('yap','1;35'),state,paint(mode,'1;32'),sep='   ',end='   ' if width>58 else '\n')
    print('master',paint(meter,'36'),f'{level}%')
    section('SOUNDS','yap <sound>')
    row('Voices','animalese villager sans cat goose duck moan')
    row('Games','balatro casino eat osu oof')
    row('Acoustic','bamboo')
    row('Effects','boom bonk bubble discord xp dialer typewriter bell')
    row('Shuffle','shuffle win-shuffle')
    section('RECORDED','yap record <name>  ·  yap delete <name>')
    if custom:
        row('Yours',' '.join(custom))
    else:
        print(paint('  nothing yet, yap record <name> captures your own keyboard','2'))
    if favorites:
        row('Favorites',' '.join(favorites))
    if settings.get('boards'):
        row('Per board',' '.join(f'{pack}' for pack in settings['boards'].values()))
    section('KEYBOARDS & SWITCHES','yap typewriter <style>')
    def grid(items,cols):
        cell = (width-2)//cols
        for start in range(0,len(items),cols):
            cells = []
            for item in items[start:start+cols]:
                text = item.ljust(cell)
                cells.append(paint(text,'1;32') if item==mode else text)
            print('  '+''.join(cells).rstrip())

    groups = {k:v for k,v in boards.items() if k not in ('Release','Spacebars','Travel')}
    groups['Boards'] += ' '+' '.join(k for k in touch if k!='unicomp')
    if not expanded:
        for label,items in groups.items():
            group = [k for k in items.split() if k in primary]
            print()
            print(paint('  '+label,'1;35'))
            grid(group,min(5,max(1,(width-2)//(max(map(len,group))+2))))
        print()
        print(paint(f'  {len(variants)} recording variants   ·   yap list variants','2'))
    else:
        section('RECORDING VARIANTS','yap <name>')
        for label,subset in [('Keycaps',[x for x in variants if x.endswith('-pbt')]),
                             ('Travel',boards['Travel'].split()),('Spacebars',boards['Spacebars'].split()),
                             ('Release',boards['Release'].split()),
                             ('Key touch',[x for r in takes for x in r if x in variants]),
                             ('Wide keys',[x for r in wideTakes for x in r])]:
            print()
            print(paint('  '+label,'1;35'))
            grid(subset,max(1,(width-2)//(max(map(len,subset))+2)))
    section('SHARING','yap pack install <thing>')
    for line in ('pack list               everything installed',
                 'pack check <path>       look inside a pack before you share it',
                 'pack export <name>      one .yap file you can send to a friend',
                 'pack install <path|url> folder, .yap, zip, tar.gz or a link',
                 'pack submit <name>      opens a pull request with your pack',
                 'ui / tray               qt picker and tray icon, needs yap-typing-qt'):
        print('  '+paint(line,'1'))
    section('CONTROLS','Tab to complete')
    print('  preview   l live   / search   tab browse   f favorite   r random')
    print('  speed     1–4 presets   ↑↓ adjust   +/- preview volume')
    controls = ['test [sound]','test --text "hi"','fav [sound]','random','volume 70','pitch 1.2',
                'mix red 70 cat 30','release on','app konsole red','bind enter boom','unbind enter',
                'mute / unmute / off','import <folder>','export [file]','doctor','update [--check|--latest|dir]','uninstall',
                'record <name>','delete <name>','device','device <n> <pack>','device auto','quiet on/off','stats --graph',
                'bench [seconds]','setup',
                'layout [code]','mouse on/off','pack list','pack export <name>','pack install <thing>',
                'pack submit <name>','ui']
    cols = min(4,max(1,width//26))
    for i in range(0,len(controls),cols):
        print(''.join('  '+paint('yap ','2')+cmd.ljust(width//cols-6) for cmd in controls[i:i+cols]).rstrip())


def meta(folder,title=None):
    path = folder/'pack.json'
    data = {}
    if path.is_file():
        try:
            data = json.loads(path.read_text())
        except (OSError, ValueError):
            data = {}
        if not isinstance(data, dict):
            data = {}
    gain = data.get('gain', 1)
    try:
        gain = min(2.0, max(0.1, float(gain)))
    except (TypeError, ValueError):
        gain = 1.0
    return {'name': str(data.get('name') or folder.name), 'declared': str(data.get('name') or ''),
            'title': str(data.get('title') or data.get('name') or title or folder.name),
            'homepage': str(data.get('homepage') or ''),
            'author': str(data.get('author') or ''),
            'description': str(data.get('description') or ''), 'license': str(data.get('license') or ''),
            'gain': gain, 'keyed': bool(data.get('keyed')),
            'version': str(data.get('version') or '1.0.0')}

def manifest(name,count=None):
    info = meta(root/name)
    if name=='animalese' or (name in styles and count==29):
        info['keyed'] = True
    return info

def layoutname():
    chosen = settings.get('layout')
    if chosen:
        return chosen
    box = Path.home()/'.config/kxkbrc'
    if box.is_file():
        found = re.search(r'^LayoutList=(.+)$',box.read_text(),re.M)
        if found:
            return found.group(1).split(',')[0].strip()
    try:
        out = subprocess.run(['setxkbmap','-query'],capture_output=True,text=True,timeout=3).stdout
    except (OSError, subprocess.SubprocessError):
        out = ''
    found = re.search(r'layout:\s*(\S+)',out)
    if found:
        return found.group(1).split(',')[0]
    return os.environ.get('XKB_DEFAULT_LAYOUT','us').split(',')[0]

def keymap(name=None,variant=None):
    name = name or layoutname()
    variant = variant or settings.get('variant')
    try:
        import ctypes
        lib = ctypes.CDLL('libxkbcommon.so.0')
    except (ImportError, OSError):
        return {}
    class Names(ctypes.Structure):
        _fields_ = [('rules',ctypes.c_char_p),('model',ctypes.c_char_p),('layout',ctypes.c_char_p),
                    ('variant',ctypes.c_char_p),('options',ctypes.c_char_p)]
    lib.xkb_context_new.restype = ctypes.c_void_p
    lib.xkb_context_new.argtypes = [ctypes.c_int]
    lib.xkb_keymap_new_from_names.restype = ctypes.c_void_p
    lib.xkb_keymap_new_from_names.argtypes = [ctypes.c_void_p,ctypes.POINTER(Names),ctypes.c_int]
    lib.xkb_state_new.restype = ctypes.c_void_p
    lib.xkb_state_new.argtypes = [ctypes.c_void_p]
    lib.xkb_state_key_get_one_sym.restype = ctypes.c_uint
    lib.xkb_state_key_get_one_sym.argtypes = [ctypes.c_void_p,ctypes.c_uint]
    lib.xkb_state_unref.argtypes = [ctypes.c_void_p]
    lib.xkb_keymap_unref.argtypes = [ctypes.c_void_p]
    lib.xkb_context_unref.argtypes = [ctypes.c_void_p]
    context = lib.xkb_context_new(0)
    if not context:
        return {}
    names = Names(None,None,name.encode(),variant.encode() if variant else None,None)
    table = lib.xkb_keymap_new_from_names(context,ctypes.byref(names),0)
    if not table:
        lib.xkb_context_unref(context)
        return {}
    state = lib.xkb_state_new(table)
    found = {}
    if state:
        for code in range(2,256):
            symbol = lib.xkb_state_key_get_one_sym(state,code+8)
            if 0x61 <= symbol <= 0x7a:
                found[code] = chr(symbol)
        lib.xkb_state_unref(state)
    lib.xkb_keymap_unref(table)
    lib.xkb_context_unref(context)
    return found

def mousepath():
    chosen = settings.get('mouse_device')
    if chosen:
        return chosen if os.access(chosen,os.R_OK) else None
    for folder in ('by-path','by-id'):
        for path in sorted((Path('/dev/input')/folder).glob('*-event-mouse')):
            if os.access(path,os.R_OK):
                return str(path)
    return None

def choices():
    return names+['shuffle']+(['mix'] if settings.get('mix') else [])

def category(name):
    if name in custom:
        return 'imported'
    if name in variants:
        return 'variant'
    if name in primary:
        return 'keyboard'
    return 'sound'

def pick(current):
    import random
    pool = [name for name in names if name!=current and name!='moan' and shelf(name)]
    return random.choice([name for name in pool if name not in variants] or pool or [current])

def favorite(name,action='toggle'):
    require(name in choices(),'unknown sound')
    if action=='toggle':
        action = 'remove' if name in favorites else 'add'
    if action=='remove' and name in favorites:
        favorites.remove(name)
    if action=='add' and name not in favorites:
        favorites.append(name)
    save(False)

@contextmanager
def output(dest):
    require(not dest.exists(),f'{dest} already exists, choose another name')
    with tempfile.NamedTemporaryFile(dir=dest.parent) as stage:
        yield stage
        stage.flush()
        os.link(stage.name,dest)

def export(path=None):
    import zipfile
    import datetime
    require((root/'voice').is_file(),'pick a pack first, yap red, then export')
    dest = Path(path).expanduser() if path else Path.cwd()/datetime.datetime.now().strftime('yap-%Y%m%d-%H%M%S.zip')
    with output(dest) as stage:
        with zipfile.ZipFile(stage,'w',zipfile.ZIP_DEFLATED) as archive:
            archive.writestr('settings.json',json.dumps(settings,indent=2))
            archive.write(root/'voice','voice')
            for name in custom:
                folder = root/name
                for item in [folder/'pack.json',*folder.glob('*.wav')]:
                    if item.is_file() and not item.is_symlink() and item.resolve().is_relative_to(root.resolve()):
                        archive.write(item,item.relative_to(root))
    print(dest.resolve())

def latest(check,stage):
    import hashlib
    import io
    import tarfile
    import urllib.error
    import urllib.request
    repo = 'realcgcristi/yap'
    def fetch(url,limit):
        with urllib.request.urlopen(url,timeout=10) as response:
            require(response.url.startswith('https://'),'expected an https download')
            data = response.read(limit+1)
            require(len(data)<=limit,'release download too large')
            return data
    try:
        info = json.loads(fetch(f'https://api.github.com/repos/{repo}/releases/latest',1024*1024))
        tag = info['tag_name']
        require(re.fullmatch(r'v[0-9]+\.[0-9]+\.[0-9]+',tag),'unexpected release tag')
        if tuple(map(int,tag[1:].split('.'))) <= tuple(map(int,version.split('.'))):
            print(f'yap {version} is up to date')
            return False
        if check:
            hint = 'update with your package manager' if packaged() else 'run yap update --latest'
            print(f'yap {tag} available (installed {version}), {hint}')
            return False
        name = f'yap-{tag[1:]}'
        asset = next((a for a in info['assets'] if a['name']==name+'.tar.gz'),None)
        require(asset and re.fullmatch('sha256:[a-f0-9]{64}',asset.get('digest') or ''),
                'no release archive with a sha256 digest')
        require(sys.stdin.isatty(),'run yap update --latest in a terminal')
        if input(f'build and install yap {tag} from github? type yes: ')!='yes':
            return False
        data = fetch(f'https://github.com/{repo}/releases/download/{tag}/{name}.tar.gz',32*1024*1024)
        require('sha256:'+hashlib.sha256(data).hexdigest()==asset['digest'],'release checksum mismatch')
        with tarfile.open(fileobj=io.BytesIO(data),mode='r:gz') as archive:
            for path in ('yap','typing.c','ui/main.cpp','ui/Makefile','ui/yap.desktop'):
                member = archive.getmember(name+'/'+path)
                require(member.isfile() and 0<member.size<=2*1024*1024,'invalid release file '+path)
                (stage/path).parent.mkdir(exist_ok=True)
                (stage/path).write_bytes(archive.extractfile(member).read())
        require(f"version = '{tag[1:]}'" in (stage/'yap').read_text().splitlines(),'release version mismatch')
        return True
    except urllib.error.HTTPError as error:
        if error.code==404:
            sys.exit('no public yap release found on github')
        raise
    except (ValueError,TypeError,KeyError,AttributeError,tarfile.TarError,EOFError):
        sys.exit('invalid github release data')

def healthy():
    invocation = None
    for delay in (0,.5,1,1.5):
        time.sleep(delay)
        status = subprocess.check_output(['systemctl','--user','show',service,'-p',
                                          'ActiveState,SubState,InvocationID'],text=True,timeout=4)
        fields = dict(line.split('=',1) for line in status.splitlines() if '=' in line)
        current = fields.get('InvocationID')
        if (fields.get('ActiveState')!='active' or fields.get('SubState')!='running'
                or not current or (invocation and current!=invocation)):
            sys.exit('the updated player stopped or restarted, rolling back')
        invocation = current

def update(source=None):
    if source=='--check':
        latest(True,None)
        return
    require(not packaged(),'this install updates with your package manager')
    import fcntl
    with (root/'update.lock').open('a') as lock:
        try:
            fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        except BlockingIOError:
            sys.exit('another yap update is running')
        rebuild(source)

def rebuild(source):
    import hashlib
    cli = here_bin()
    ui = cli.with_name('yap-ui')
    with tempfile.TemporaryDirectory(dir=root) as tmp:
        stage = Path(tmp)
        if source=='--latest':
            if not latest(False,stage):
                return
        else:
            src = Path(source).expanduser().resolve() if source else root
            require((src/'typing.c').is_file() and (not source or (src/'yap').is_file()),
                    'expected a source folder containing yap and typing.c')
            files = ['typing.c']
            if source:
                files.append('yap')
                if ui.is_file():
                    files.extend(['ui/Makefile','ui/main.cpp','ui/yap.desktop'])
            for path in files:
                (stage/path).parent.mkdir(exist_ok=True)
                shutil.copyfile(src/path,stage/path)
            if source:
                require(sys.stdin.isatty(),'run yap update <dir> in a terminal')
                sums = src/'SHA256SUMS'
                if sums.is_file():
                    lines = sums.read_text().splitlines()
                    for path in files:
                        digest = hashlib.sha256((stage/path).read_bytes()).hexdigest()
                        require(f'{digest}  {path}' in lines,'checksum missing or incorrect for '+path)
                else:
                    print('no SHA256SUMS, only continue if you trust this local source')
                if input(f'build and install from {src}? type yes: ')!='yes':
                    return
        if source:
            compile((stage/'yap').read_text(),'yap','exec')
        flags = subprocess.check_output(['pkg-config','--cflags','--libs','libpipewire-0.3','sndfile'],text=True)
        binary = stage/'typing'
        subprocess.run(['cc','-O2','-Wall','-Wextra','-Werror',str(stage/'typing.c'),'-o',str(binary),
                        *shlex.split(flags),'-lm'],check=True)
        targets = {root/'typing':binary}
        if source:
            targets.update({root/'typing.c':stage/'typing.c',cli:stage/'yap'})
            if ui.is_file():
                subprocess.run(['make','-C',str(stage/'ui')],check=True)
                targets[ui] = stage/'ui/yap-ui'
        def replace(dest,new):
            if new is None:
                dest.unlink(missing_ok=True)
                return
            with tempfile.NamedTemporaryFile(dir=dest.parent,delete=False) as out:
                temp = Path(out.name)
            try:
                shutil.copyfile(new,temp)
                temp.chmod(0o644 if dest==root/'typing.c' else 0o755)
                require(temp.read_bytes()==new.read_bytes(),'copy failed for '+str(dest))
                temp.replace(dest)
            finally:
                temp.unlink(missing_ok=True)

        backups = {}
        running = active()
        try:
            for dest,new in targets.items():
                old = stage/(dest.name+'.old') if dest.exists() else None
                if old:
                    shutil.copy2(dest,old)
                replace(dest,new)
                backups[dest] = old
            if running:
                system('restart')
                healthy()
        except BaseException:
            for dest,old in backups.items():
                replace(dest,old)
            if running and backups:
                system('restart')
            raise
    print('updated yap, reopen the picker if running' if source else 'rebuilt installed engine')


def uninstall():
    home = Path.home()
    require(sys.stdin.isatty(),'run yap uninstall interactively')
    if packaged():
        print('Yap came from a package, so pacman owns the files.')
        if input('type uninstall to stop it and see the commands: ')!='uninstall':
            return
        system('disable','--now')
        print('remove the package  sudo pacman -Rns yap-typing yap-typing-qt')
        print('plasma widget      pacman -Rns yap-typing-qt owns it, nothing to do')
        print('udev rule          sudo rm /etc/udev/rules.d/60-yap-typing.rules')
        print('input group        sudo gpasswd -d $USER input')
        print('your packs stay in',root)
        return
    print('Remove Yap, its service and completions? A local backup will keep your packs and settings.')
    if input('type uninstall to confirm: ')!='uninstall':
        return
    system('disable','--now')
    backup = Path(tempfile.mkdtemp(prefix='yap-removed-',dir=root.parent))
    shutil.move(root,backup/root.name)
    files = ['.config/systemd/user/'+service,'.local/bin/yap','.local/bin/typing','.local/bin/yap-ui',
             '.local/share/applications/yap.desktop','.local/share/icons/hicolor/64x64/apps/yap.png',
             '.config/fish/completions/yap.fish','.config/fish/completions/typing.fish',
             '.local/share/bash-completion/completions/yap','.local/share/bash-completion/completions/typing']
    for name in files:
        p = home/name
        if p.exists() or p.is_symlink():
            dest = backup/name
            dest.parent.mkdir(parents=True,exist_ok=True)
            shutil.move(p,dest)
    rc = home/'.zshrc'
    if rc.exists():
        rc.write_text(rc.read_text().replace('source "$HOME/.local/share/typing-sounds/yap.zsh"\n',''))
    subprocess.run(['systemctl','--user','daemon-reload'],check=True)
    print('removed. backup:',backup)
    print('left alone: the udev rule in /etc/udev/rules.d, your input group membership,')
    print('            and the plasma widget if you added it: kpackagetool6 --remove org.yap.quick')

def test(words):
    import curses
    import fcntl
    import argparse
    parser = argparse.ArgumentParser(prog='yap test')
    parser.add_argument('sound',nargs='?',default=mode)
    parser.add_argument('style',nargs='?')
    parser.add_argument('--text')
    args = parser.parse_args(words)
    require(sys.stdin.isatty() and sys.stdout.isatty(),'run yap test in a terminal')
    chosen = args.sound
    if args.style:
        require(chosen=='typewriter' and sound(args.style) in styles,'see yap list for switch styles')
        chosen = args.style
    if chosen not in choices():
        chosen = sound(chosen)
    text = ' '.join(args.text.split()) if args.text else None
    lock = os.open(root,os.O_RDONLY)
    try:
        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        return curses.wrapper(preview,chosen,text)
    except BlockingIOError:
        sys.exit('a preview is already open')
    except KeyboardInterrupt:
        return None
    finally:
        os.close(lock)


def preview(screen, chosen, customText):
    import curses
    import random
    import select
    import time

    curses.curs_set(0)
    curses.set_escdelay(40)
    accent = curses.A_BOLD
    if curses.has_colors() and 'NO_COLOR' not in os.environ:
        curses.use_default_colors()
        curses.init_pair(1,curses.COLOR_CYAN,-1)
        accent |= curses.color_pair(1)

    sentences = (
        'my cat ran sudo. i sleep outside now.',
        'i use arch btw. my printer uses paper.',
        'the goose has declined my pull request.',
        'my wifi is called dialup. it is a threat.',
        'my rubber duck just asked for a raise.',
        'i blinked and vim saved me as a file.',
        'my last brain cell has 41 tabs open.',
        'the villager wants six emeralds for rent.',
        'i pressed enter and the door opened.',
        'my backup plan is also on this drive.',
        'my cat has been typing for three hours.',
        'the bug left when i called my coworker.',
        'i closed my laptop. it kept working without me.',
        'my keyboard is louder than my opinions.',
        'i asked for a byte. he ate the whole disk.',
        'the cake was a symbolic link.',
        'i gave my roomba a knife. it has borders.',
        'i just got friendzoned by bluetooth.',
        'my password hint is good luck.',
        'the wifi is fine. the pigeon is tired.',
        'i sneezed and named a javascript library.',
        'i tried to touch grass. permission denied.',
        'my code works. nobody breathe.',
        'i owe tom nook my entire downloads folder.',
        'my sleep schedule is in another timezone.',
        'i bought a silent switch and installed yap.',
        'the meeting could have been a meow.',
        'i put a potato in my pc. now it has chips.',
        'my mouse saw the cat and disconnected.',
        'i have two moods. caps lock and naps.',
        'the captcha made me question everything.',
        'i opened the fridge in a new tab.',
        'i fixed the typo in the wrong branch.',
        'the cloud is a very tall hard drive that bills monthly.',
        'my code passed. i am the prime suspect.',
        'i muted discord and installed discord.',
        'i said pspsps and the printer woke up.',
        'my cat stepped on f and paid respects.',
        'my dog knows sit. my code knows stay.',
        'the cat folded my laptop. with me in it.',
        'my fish has seen the screensaver. he wants more.',
        'the vet says my mouse needs more space.',
        'i taught the parrot my ringtone. help.',
        'my cat is typing. please respect his work.',
        'my dog ate my homework. it was a pdf.',
        'i took the cone off. he licked the router.',
        'my hamster is the reason we have power.',
        'the cat picked a font. it was bold.',
        'my cat has a job. he holds down shift.',
        'the goose knows where i parked.',
        'i fed a duck once. now i manage a pond.',
        'the ducks at the park know my legal name.',
        'i lost a staring contest to a jpeg.',
        'i waved back at a security camera.',
        'i said you too at my own birthday party.',
        'i tried to zoom in on a paper map.',
        'i wore noise cancelling socks. still loud.',
        'my phone is on silent. so am i.',
        'i got a standing desk. i lean now.',
        'i went outside. the graphics are insane.',
        'i went for a run. the bus still left.',
        'i got my steps in looking for my watch.',
        'i packed light. i forgot my pants.',
        'i put on a podcast to hear myself chew.',
        'i took a nap and woke up in a new patch.',
        'i closed my eyes for a second. rent is due.',
        'my alarm clock and i are in negotiations.',
        'i set an alarm to snooze it. progress.',
        'i dreamed i was late. work was fine without me.',
        'i made a list. now i need a list finder.',
        'i joined a gym for the water pressure.',
        'i bought a planner. it arrives yesterday.',
        'the chair made that noise. the chair did it.',
        'i reheated my coffee until it was soup.',
        'i ordered a small coffee. it had lore.',
        'i put ice in my tea. now it has bones.',
        'i blew on the spoon. the soup is still hot.',
        'i cut the pizza into six. i got four.',
        'i ate the receipt. no proof of purchase.',
        'my bread rose. i did not.',
        'i toasted a bagel on the wrong setting.',
        'the smoke alarm gave dinner a standing ovation.',
        'i meal prepped six bowls of cereal.',
        'the fridge light saw me again.',
        'the last fry was load bearing.',
        'i peeled a banana from the admin end.',
        'the pasta said al dente. i said toothless.',
        'i put my lasagna in airplane mode.',
        'i dropped my sandwich. the floor won.',
        'i asked for extra pickles. they sent a jar.',
        'my fortune cookie said see manager.',
        'i gave the barista my github username.',
        'the waiter said enjoy. i said git pull.',
        'my keyboard cost more than the desk it sits on.',
        'i lubed one switch. see you in november.',
        'i paid extra for the sound of less sound.',
        'the spacebar has a studio apartment.',
        'my escape key is looking at flights.',
        'i pressed home. i am still at work.',
        'i pressed end. the meeting continued.',
        'i pressed pause. the argument kept going.',
        'i held shift. my coworker went home.',
        'i pressed insert. nothing has ever been inserted.',
        'my keyboard has a dedicated crumbs tray.',
        'i vacuumed my desk and lost three keys.',
        'i bought a tiny keyboard. my hands are not tiny.',
        'my pinky has unionized over ctrl.',
        'i took a keycap off. the switch was hiding.',
        'the stabilizers are emotionally unavailable.',
        'i can quit buying switches any time.',
        'i ordered samples. they came with a desk.',
        'my neighbors just bound mute to my door.',
        'i bound enter to a goose. big day at work.',
        'i typed a smiley and the whole pond replied.',
        'i wrote a novel in the sound settings.',
        'this is my fifth favorite spacebar today.',
        'i need a quieter way to type quietly.',
        'i am speedrunning the settings menu. any percent.',
        'one more sound and i will start working.',
        'i came here to code. anyway listen to this.',
        'no thoughts. just little plastic noises.',
        'you have been promoted to chief yapper.',
        'this sentence is sponsored by backspace.',
        'the next sound will fix my life.',
        'i made a typo in my apology for the typo.',
        'the semicolon is on paid leave.',
        'i named a variable after my biggest fear.',
        'the code is self explanatory. it screamed.',
        'i wrote a todo to find my other todo.',
        'my code has a single point of me.',
        'i fixed a race condition by losing.',
        'i have a stable build. it crashes daily.',
        'i changed one pixel. the footer is in orbit.',
        'i centered a div. dad finally called.',
        'my css works if you stand over there.',
        'i used a light theme. my eyes filed a report.',
        'my dark mode needs a flashlight. still better.',
        'i pushed to main and went swimming.',
        'i put my resume in the known issues.',
        'i am the reason we have a staging server.',
        'my first commit was an apology.',
        'i squashed my commits. one squeaked.',
        'i merged two branches and got a shrub.',
        'i opened a pull request. it pulled back.',
        'i gave my own haircut two stars.',
        'git blame brought up my baby photos.',
        'i left a comment. it aged like milk.',
        'i ran make clean. the dishes remain.',
        'i ran top. i was not on the list.',
        'i ran whoami and needed a minute.',
        'i typed exit and another shell appeared.',
        'i changed my shell. the prompt is still judging me.',
        'the kernel panicked. we held hands.',
        'i installed gentoo. my son finished it.',
        'i tried linux once. now i own a soldering iron.',
        'my desktop has more rice than my kitchen.',
        'i use wayland. my screen is a secret.',
        'i gave my terminal a hat. it asked for a scarf.',
        'i found the bug. it pays rent now.',
        'i restarted the router. the sun came out.',
        'the loading bar stopped to smell the roses.',
        'i clicked remind me later. it got personal.',
        'i accepted all cookies. still no cookies.',
        'i rejected all cookies except oatmeal.',
        'i am not a robot. nice try toaster.',
        'the captcha asked for inner peace. i failed twice.',
        'i put my phone in rice. now it has ads.',
        'i cleared my cache and forgot my name.',
        'my hard drive makes a thoughtful noise.',
        'i can hear the exact moment chrome opens.',
        'i downloaded more ram. it came as a goat.',
        'the usb went in first try. nobody saw.',
        'my monitor is curved from peer pressure.',
        'my fans are loud for such a small audience.',
        'my pc boots in nine seconds. i need a minute.',
        'i am using all 16 cores to draw a frog badly.',
        'the cloud is full. please stop raining.',
        'i named my airpods where are you.',
        'bluetooth connected to the family car.',
        'i unmuted to say i was on mute.',
        'i joined the call as a ceiling fan.',
        'my mic was on for the entire sandwich.',
        'i shared the wrong screen in full hd.',
        'i laughed on mute and coughed in stereo.',
        'i left the meeting but my forehead stayed.',
        'my webcam has seen enough.',
        'the group chat is typing. i fear the worst.',
        'i sent a voice note with subtitles.',
        'the villager said hmm. fair point.',
        'i sold a stick and crashed the economy.',
        'i gave a zombie a helmet. now we wait.',
        'i dug straight down for research.',
        'i built a dirt house with a guest wing.',
        'my minecraft dog is still at the old base.',
        'the creeper was trying to tell me a secret.',
        'i put silk touch on my emotional baggage.',
        'i spent three diamonds on a very fast hoe.',
        'the iron golem remembers what i did.',
        'i slept in the nether. once.',
        'i traded my bed for an emerald. long night.',
        'i punched a tree. the tree called hr.',
        'i caught a sea bass. of course i did.',
        'isabelle just announced my browser history.',
        'tom nook put a lien on my pockets.',
        'i paid off my house. he built more house.',
        'my island has one star and six parking lots.',
        'i gave a frog an umbrella. he looked hurt.',
        'i donated a moth. blathers has blocked me.',
        'i bought turnips and forgot about time.',
        'i rolled a one on a revolving door.',
        'the tutorial boss asked if i was okay.',
        'i parried the terms and conditions.',
        'i used my last potion to make room.',
        'i saved before talking to the cashier.',
        'i spent an hour naming a save file.',
        'the npc walked faster when i got close.',
        'i skipped the cutscene. who is this man.',
        'i picked stealth. my boots picked jazz.',
        'i missed the rhythm in the pause menu.',
        'i lost at solitaire. suspicious opponent.',
        'my joker has a gambling problem.',
        'i played a pair. the game played me.',
        'i sold my best card to see what happens.',
        'i have one heart and no useful potions.',
        'the boss has a second health insurance plan.',
        'i beat the game. the credits beat me.',
        'i tried fishing. the fish had other plans.',
        'the moon lord can wait. i need a chair.',
        'i opened a chest and it opened me.',
        'i threw a boomerang. this will come up later.',
        'the boomerang came back. anyway.',
        'i am legally required to finish this sen',
        'my cat just opened a second terminal.',
        'i typed ps and my cat came running.',
        'i asked for root and got a carrot.',
        'my shell has a better theme than my life.',
        'i ran man man. still no idea how to be one.',
        'i ran free. the landlord disagreed.',
        'i ran less. my watch was disappointed.',
        'i ran history and ruined my own alibi.',
        'i ran du and the owl outside answered.',
        'i ran yes. that was a lot of commitment.',
        'i typed clear and walked into a window.',
        'i typed touch fish. he was slippery.',
        'i made a folder called later. it is full.',
        'i have a folder named final for legal reasons.',
        'i backed up my files onto the same desk.',
        'i put my taxes in the fiction section.',
        'my printer only works when i threaten it.',
        'my bluetooth speaker just said goodbye first.',
        'the printer is out of cyan. so am i.',
        'my desk has a drawer full of old decisions.',
        'i have a cable for that. no not that one.',
        'i charged my phone all night with hope.',
        'one earbud is at home. one is on tour.',
        'my monitor is on a stack of old ambitions.',
        'my cable management is load bearing.',
        'the aux cable is getting custody of the car.',
        'i am one adapter away from happiness.',
        'my terminal has better padding than my chair.',
        'i bought a keyboard to use the arrow keys.',
        'i just spent real money on a different clack.',
        'my spacebar has a little echo in it in it.',
        'i took apart my switch. spring has sprung.',
        'my desk mat is large enough for a tenant.',
        'my keyboard has a deeper voice than me.',
        'i forgot what the original sound was.',
        'somewhere a duck is testing human noises.',
        'you are now manually blinking. sorry.',
        'the left arrow is just a tiny undo fish.',
        'you can stop scrolling whenever you want.',
        'this one sounds expensive. pick it.',
        'pressing up makes me talk faster. rude.',
        'i was halfway through a perfectly good joke.',
        'this is a lot of work to avoid doing work.',
        'i am typing this with two tiny spoons.',
        'i have no hands and i type faster than you.',
        'please do not speed me up. i have asthma.',
        'i had a better joke but you hit right.',
        'i was going to say something very impor',
        'i taught my fridge to hum in a minor.',
        'my dentist said floss. i hit the emote.',
        'i drank decaf and saw the terms of service.',
        'i bought a cactus. it needs space too.',
        'my plant leans away when i start talking.',
        'i tried to make a salad. i made a sandwich.',
        'i made a tiny pizza for the pizza cutter.',
        'the bread is doing all the work in this meal.',
        'i told a joke in the elevator. it went down.',
        'i got ghosted by a haunted house.',
        'the escalator ate my shoelace and left.',
        'i named my horse glue to keep him humble.',
        'my goldfish has a better attention span than',
        'the snail took a shortcut. see you in june.',
        'i put a tiny hat on a very serious frog.',
        'i tipped a cow. incredible service.',
        'i opened a bag of chips in stealth mode.',
        'the entire bus heard my duolingo lesson.',
        'the cashier knows my usual. time to move.',
        'my eggs expired during the intro cutscene.',
    )

    def gems():
        last = None
        while True:
            deck = random.sample(sentences,len(sentences))
            if deck[0] == last:
                deck[0],deck[-1] = deck[-1],deck[0]
            yield from deck
            last = deck[-1]

    lines = gems()
    sentence = customText or next(lines)
    speed = 120
    level = 100
    codes = {' ':57,'.':52,',':51,'/':53,'\n':28}
    for start,row in [(2,'1234567890'),(16,'qwertyuiop'),(30,'asdfghjkl'),(44,'zxcvbnm')]:
        codes.update(zip(row,range(start,start+len(row))))
    options = [name for name in names if shelf(name)]
    require(options,'no sound packs installed')
    if any(name!='moan' for name in options):
        options.append('shuffle')
    if settings.get('mix') and all(shelf(name) for name in settings['mix']):
        options.append('mix')
    if chosen not in options:
        chosen = fallback()
    index = options.index(chosen)
    page = 'auto'
    query = ''
    cursor = 0
    typed = ''
    started = hits = correct = 0
    peak = 0
    tested = False
    presets = [40,80,120,200]

    def note():
        if not tested:
            return
        data = settings.setdefault('stats',{})
        data['tests'] = data.get('tests',0)+1
        data['last'] = peak
        data['best'] = max(data.get('best',0),peak)
        save(False)

    def matches():
        return [s for s in options if query in s and (page!='favorites' or s in favorites)]

    def draw():
        nonlocal peak
        h,w = screen.getmaxyx()
        width = min(66,w-4)
        screen.erase()
        if width < 26 or h < 9:
            screen.addnstr(0,0,'enlarge terminal',max(0,w-1))
            screen.refresh()
            return
        x = (w-width)//2
        y = max(0,(h-10)//2)
        def put(line,text,attr=0):
            if y+line<h:
                screen.addnstr(y+line,x,text,width,attr)
        label = options[index]
        star = '★' if label in favorites else '☆'
        info = f'↑↓ {speed} wpm   ± {level}%'
        put(0,f'yap  {star} {label}'[:width-len(info)-1].ljust(width-len(info))+info,accent)
        put(1,'─'*width,curses.A_DIM)
        if page in ('browse','favorites'):
            found = matches()
            put(2,('favorites' if page=='favorites' else 'sounds')+f'  /{query}▏   {len(found)} matches',accent)
            rows = min(10,h-y-6)
            first = max(0,min(cursor-rows//2,len(found)-rows))
            if not found:
                put(4,'no matches' if query else 'press ctrl-f on a sound to favorite it')
            for pos in range(first,min(len(found),first+rows)):
                name = found[pos]
                group = category(name)
                line = ('★ ' if name in favorites else '  ')+name
                put(4+pos-first,line.ljust(max(0,width-len(group)))+group,
                    curses.A_REVERSE if pos==cursor else 0)
            put(5+rows,'↑↓ move  enter preview  ctrl-f favorite  tab favorites  esc back',curses.A_DIM)
        elif page=='confirm':
            put(3,f'play {label} system-wide until ctrl-c?' if portable else f'use {label}?',accent)
            put(6,'enter confirm   esc back',curses.A_DIM)
        elif page=='live':
            left = max(0,len(typed)-width+6)
            put(2,sentence[left:left+width],curses.A_DIM)
            put(3,typed[left:]+'▏',accent)
            elapsed = max(.5,time.monotonic()-started)
            pace = round(len(typed)*12/elapsed)
            peak = max(peak,pace)
            put(5,f'{pace} wpm   {round(correct*100/hits) if hits else 100}% accuracy   {hits} keys')
            put(7,'live   type the line above   enter reset   esc back',curses.A_DIM)
        else:
            text = sentence[:n]
            if len(text)>=width:
                text = '…'+text[-(width-2):]
            put(3,text+('▏' if n<len(sentence) else ''),curses.A_BOLD)
            put(5,'← → sound   l live   / search   tab browse   f favorite')
            put(6,'1–4 speed   ± volume   r random   n new   space replay',curses.A_DIM)
            put(7,'enter select   esc quit',curses.A_DIM)
        screen.refresh()

    while True:
        n = 0
        draw()
        argv,env,_ = plan(options[index])
        with subprocess.Popen(argv,cwd=root,env=env,stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE,bufsize=0) as player:
            try:
                require(select.select([player.stdout],[],[],3)[0] and player.stdout.readline()==b'ready\n',
                        'preview audio unavailable, try yap doctor')
                def send(code):
                    player.stdin.write(bytes([code]))
                send(155+level//2)
                due = time.monotonic()+.2
                lift = None
                while True:
                    draw()
                    now = time.monotonic()
                    deadlines = []
                    if page=='auto' and n<len(sentence):
                        deadlines.append(due)
                    if lift:
                        deadlines.append(lift)
                    screen.timeout(max(1,int((min(deadlines)-now)*1000)) if deadlines else -1)
                    try:
                        k = screen.get_wch()
                    except curses.error:
                        k = None
                    now = time.monotonic()
                    if lift and now>=lift:
                        send(0)
                        lift = None
                    enter = k in ('\n','\r',curses.KEY_ENTER)
                    back = k in ('\x7f','\b',curses.KEY_BACKSPACE)
                    if page=='confirm':
                        if enter:
                            note()
                            return options[index]
                        if k=='\x1b':
                            page = 'auto'
                        continue
                    if page in ('browse','favorites'):
                        found = matches()
                        if k=='\x1b':
                            page = 'auto'
                        elif k=='\t':
                            page = 'favorites' if page=='browse' else 'browse'
                            cursor = 0
                        elif enter and found:
                            index = options.index(found[cursor])
                            page = 'auto'
                            n = 0
                            due = time.monotonic()
                            break
                        elif k in (curses.KEY_UP,curses.KEY_DOWN) and found:
                            cursor = (cursor+(1 if k==curses.KEY_DOWN else -1))%len(found)
                        elif back:
                            query = query[:-1]
                            cursor = 0
                        elif k=='\x06' and found:
                            favorite(found[cursor])
                            found = matches()
                            cursor = min(cursor,max(0,len(found)-1))
                        elif isinstance(k,str) and k.isprintable():
                            query += k.lower()
                            cursor = 0
                        continue
                    if page=='live':
                        if k=='\x1b':
                            page = 'auto'
                            n = 0
                            due = now
                            continue
                        if enter:
                            typed = ''
                            started = hits = correct = 0
                            send(28)
                        elif back:
                            typed = typed[:-1]
                            send(14)
                        elif isinstance(k,str) and k.isprintable():
                            started = started or now
                            correct += sentence[len(typed):len(typed)+1]==k
                            hits += 1
                            tested = True
                            typed += k
                            send(codes.get(k.lower(),57))
                        else:
                            continue
                        lift = now+.055
                        continue
                    if k in ('q','\x1b'):
                        note()
                        return
                    if enter:
                        page = 'confirm'
                        continue
                    if k in ('/','\t'):
                        page = 'browse'
                        query = ''
                        cursor = index if k=='\t' else 0
                        continue
                    if k=='l':
                        page = 'live'
                        typed = ''
                        started = hits = correct = 0
                        continue
                    if k=='f':
                        favorite(options[index])
                    if k in ('+','=','-','_'):
                        level = max(0,min(200,level+(10 if k in ('+','=') else -10)))
                        send(155+level//2)
                    if k in (curses.KEY_UP,curses.KEY_DOWN,'1','2','3','4'):
                        if isinstance(k,str):
                            speed = presets[int(k)-1]
                        else:
                            speed = min(360,max(20,speed+(10 if k==curses.KEY_UP else -10)))
                        if n==len(sentence):
                            n = 0
                        due = now
                    if k in (curses.KEY_LEFT,curses.KEY_RIGHT,'r'):
                        if k=='r':
                            index = options.index(pick(options[index]))
                        else:
                            index = (index+(1 if k==curses.KEY_RIGHT else -1))%len(options)
                        sentence = customText or next(lines)
                        break
                    if k=='n':
                        sentence = next(lines)
                    if k in (' ','n'):
                        n = 0
                        due = now
                    if n<len(sentence) and now>=due:
                        char = sentence[n]
                        send(codes.get(char.lower(),57))
                        n += 1
                        interval = 12/speed
                        lift = now+min(.055,interval*.55)
                        due = now+interval*(2.3 if char in '.!?' else random.uniform(.8,1.2))
            finally:
                player.terminate()

def packjson(args):
    kind = args[0] if args else 'packs'
    require(len(args)<=1 and kind in ('packs','status'),'use yap --json packs or yap --json status')
    if kind=='status':
        print(json.dumps({'mode':mode,'quiet':bool(settings.get('quiet')),
                          'device':'auto' if not settings.get('boards') else f"{len(settings['boards'])} boards",
                          'mouse':bool(settings.get('mouse')),
                          'layout':layoutname(),'active':active(),'volume':volumes.get('master',100)}))
        return
    rows = []
    for name in names:
        count = len(list((root/name).glob('*.wav')))
        info = manifest(name,count)
        rows.append({'name':name,'title':info['title'],'author':info['author'],
                     'description':info['description'],'license':info['license'],'gain':info['gain'],
                     'keyed':info['keyed'],'local':name in custom,'current':name==mode,
                     'favorite':name in favorites,'volume':volumes.get(name,100),
                     'clips':count})
    print(json.dumps(rows))

def audition(name):
    import select as watch
    name = sound(name)
    argv,env,_ = plan(name)
    with subprocess.Popen(argv,cwd=root,env=env,stdin=subprocess.PIPE,stdout=subprocess.PIPE,
                          stderr=subprocess.DEVNULL,bufsize=0) as player:
        require(watch.select([player.stdout],[],[],4)[0] and player.stdout.readline()==b'ready\n',
                'preview audio unavailable, try yap doctor')
        try:
            for code in (21,30,25,30,31,32,18,19,20):
                player.stdin.write(bytes([code]))
                player.stdin.flush()
                time.sleep(.11)
            time.sleep(.35)
        finally:
            player.terminate()
            player.wait(timeout=3)

def layoutcmd(*words):
    require(len(words)<=2 and all(re.fullmatch(r'[a-z0-9_-]{2,12}',w) for w in words),
            'use yap layout [code [variant]], yap layout reset or yap layout')
    if words and words[0]=='reset':
        require(len(words)==1,'use yap layout reset')
        settings.pop('layout',None)
        settings.pop('variant',None)
        save()
        print('layout auto',layoutname())
        return
    if not words:
        name = layoutname()
        variant = settings.get('variant')
        letters = keymap(name,variant)
        label = f'{name} {variant}' if variant else name
        print(f'layout {label}',f'{len(letters)} letters mapped' if letters else 'no keymap available')
        if not settings.get('layout'):
            print('following the desktop session, pick one with yap layout fr')
        return
    letters = keymap(*words)
    label = ' '.join(words)
    require(letters,f'no keymap for {label}, see localectl list-x11-keymap-layouts')
    settings['layout'] = words[0]
    if len(words)>1:
        settings['variant'] = words[1]
    else:
        settings.pop('variant',None)
    save()
    print(f'layout {label}, {len(letters)} letters mapped')

def mousecmd(*words):
    require(len(words)<=2,'use yap mouse, yap mouse on, yap mouse off or yap mouse device <path>')
    if words and words[0]=='device':
        require(len(words)==2,'use yap mouse device <path> or yap mouse device auto')
        if words[1]=='auto':
            settings.pop('mouse_device',None)
        else:
            require(Path(words[1]).exists() and os.access(words[1],os.R_OK),'that device is not readable')
            settings['mouse_device'] = os.path.abspath(words[1])
        save()
        print('mouse device',mousepath() or 'none')
        return
    if words and words[0] in ('on','off'):
        require(len(words)==1,'use yap mouse on or yap mouse off')
        enabled = words[0]=='on'
        require(not enabled or (root/'mouse').is_dir(),'mouse clicks are not installed, run yap update')
        settings['mouse'] = enabled
        save()
    elif words:
        sys.exit('use yap mouse, yap mouse on or yap mouse off')
    print('mouse','on' if settings.get('mouse') else 'off')
    print('device',mousepath() or 'none found')
    print('clicks',len(list((root/'mouse').glob('*.wav'))))

def uitool():
    local = Path.home()/'.local/bin/yap-ui'
    for candidate in (here_bin().with_name('yap-ui'),'yap-ui',prefix/'bin/yap-ui',local):
        found = shutil.which(str(candidate))
        if found:
            os.execv(found,[found])
    sys.exit('install the yap-typing-qt package or run make -C ui install PREFIX="$HOME/.local" from the checkout')

def unpacked(path):
    import tarfile
    import zipfile
    path = Path(path).expanduser()
    require(path.exists(),f'no such pack: {path}')
    if path.is_dir():
        return path,None
    require(path.suffix.lower() in ('.zip','.yap','.tar','.tgz','.gz'),'expected a folder, .yap, .zip or .tar.gz')
    tmp = Path(tempfile.mkdtemp(dir=root))
    def safe(name,target):
        require(name and not Path(name).is_absolute() and '..' not in Path(name).parts,
                'refusing a pack with unsafe paths')
        require(Path(target,name).resolve().is_relative_to(Path(target).resolve()),
                'refusing a pack with unsafe paths')
    limit = 16*1024*1024
    try:
        if path.suffix.lower() in ('.zip','.yap'):
            with zipfile.ZipFile(path) as archive:
                items = archive.infolist()
                require(len(items)<=512,'too many files in that pack')
                require(sum(item.file_size for item in items)<=limit,'that pack is too big')
                for item in items:
                    require(not (item.external_attr>>16) & 0o170000 == 0o120000,'refusing a pack with symlinks')
                    safe(item.filename,tmp)
                archive.extractall(tmp)
        else:
            with tarfile.open(path) as archive:
                items = archive.getmembers()
                require(len(items)<=512,'too many files in that pack')
                require(sum(item.size for item in items)<=limit,'that pack is too big')
                for item in items:
                    require(not (item.issym() or item.islnk()),'refusing a pack with links')
                    require(item.isfile() or item.isdir(),'expected regular files in that pack')
                    safe(item.name,tmp)
                archive.extractall(tmp)
    except (zipfile.BadZipFile,tarfile.TarError) as problem:
        shutil.rmtree(tmp,ignore_errors=True)
        sys.exit(f'broken archive: {problem}')
    except BaseException:
        shutil.rmtree(tmp,ignore_errors=True)
        raise
    inside = list(tmp.iterdir())
    folder = inside[0] if len(inside)==1 and inside[0].is_dir() else tmp
    if not any(folder.glob('*.wav')):
        shutil.rmtree(tmp,ignore_errors=True)
        sys.exit('expected one pack with wav files in that archive')
    return folder,tmp

spdx = {name.lower():name for name in """0BSD AGPL-3.0-only AGPL-3.0-or-later Apache-2.0 Artistic-2.0
BSD-2-Clause BSD-3-Clause BSD-4-Clause C-UDA-1.0 CC-BY-1.0 CC-BY-2.0 CC-BY-2.5 CC-BY-3.0 CC-BY-4.0
CC-BY-NC-4.0 CC-BY-NC-ND-4.0 CC-BY-NC-SA-4.0 CC-BY-ND-4.0 CC-BY-SA-1.0 CC-BY-SA-2.0 CC-BY-SA-2.5
CC-BY-SA-3.0 CC-BY-SA-4.0 CC-PDDC CC0-1.0 CDLA-Permissive-2.0 EPL-2.0 GPL-2.0-only GPL-2.0-or-later
GPL-3.0-only GPL-3.0-or-later ISC LGPL-2.1-only LGPL-2.1-or-later LGPL-3.0-only LGPL-3.0-or-later MIT
MIT-0 MPL-2.0 ODC-By-1.0 ODbL-1.0 PDDL-1.0 Unlicense WTFPL Zlib""".split()}

def validate(folder):
    problems = []
    for item in folder.iterdir():
        if item.is_symlink() or not item.is_file() or (item.name!='pack.json' and item.suffix!='.wav'):
            problems.append(f'unexpected file or link, {item.name}')
    clips = sorted(folder.glob('*.wav'))
    if not 1 <= len(clips) <= 256:
        problems.append(f'{len(clips)} wav files, expected 1 to 256')
    frames = 0
    stems = [clip.stem for clip in clips]
    if all(stem.isdecimal() for stem in stems):
        clips.sort(key=lambda clip:int(clip.stem))
        if any(int(clip.stem)!=i for i,clip in enumerate(clips)):
            problems.append('clips must run from 0.wav to the last one with no gaps')
    elif stems != list('abcdefghijklmnopqrstuvwxyz'):
        problems.append('clips must be 0.wav and up, or a.wav to z.wav')
    for clip in clips:
        if clip.is_symlink() or not clip.is_file():
            continue
        try:
            with wave.open(str(clip)) as take:
                rate,channels,width,count = (take.getframerate(),take.getnchannels(),
                                            take.getsampwidth(),take.getnframes())
                if (rate,channels,width)!=(22050,1,2):
                    problems.append(f'{clip.name} is {rate}hz {channels}ch {width*8}bit, expected 22050hz mono 16bit')
                    continue
                if not 110 <= count <= 16384:
                    problems.append(f'{clip.name} is {count} frames, expected 110 to 16384')
                    continue
                raw = take.readframes(count)
        except (OSError,wave.Error,EOFError) as problem:
            problems.append(f'{clip.name} unreadable, {problem}')
            continue
        if len(raw)!=count*2:
            problems.append(f'{clip.name} is shorter than its header says')
            continue
        peak = max(map(abs,array.array('h',raw)),default=0)
        if peak >= 32767:
            problems.append(f'{clip.name} hits full scale, it will clip')
        if peak < 263:
            problems.append(f'{clip.name} is silent, peak {peak} of 32767')
        frames += count
    if frames > 22050*120:
        problems.append('clips add up to more than two minutes')
    data = {}
    info = folder/'pack.json'
    if info.is_file() and not info.is_symlink():
        try:
            data = json.loads(info.read_text())
        except (OSError,ValueError) as problem:
            problems.append(f'pack.json {problem}')
            data = {}
        if not isinstance(data,dict):
            problems.append('pack.json must be an object')
            data = {}
        for field,value in data.items():
            if field=='gain':
                if type(value) not in (int,float) or not .1<=value<=2:
                    problems.append('pack.json gain must be a number from 0.1 to 2')
            elif field=='keyed':
                if not isinstance(value,bool):
                    problems.append('pack.json keyed must be true or false')
                elif value and len(clips) not in (26,29):
                    problems.append('a keyed pack needs 26 or 29 clips')
            elif field not in ('name','title','author','description','license','homepage','version'):
                problems.append(f'pack.json has an unknown field, {field}')
            elif not isinstance(value,str):
                problems.append(f'pack.json {field} must be text')
            elif any(ord(c)<32 for c in value):
                problems.append(f'pack.json {field} has control characters')
            elif field=='name' and not re.fullmatch('[a-z0-9][a-z0-9-]{0,59}',value):
                problems.append('pack.json name must be lowercase letters, digits and hyphens')
            elif field=='version' and not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9a-z.-]+)?(?:\+[0-9a-z.-]+)?',value):
                problems.append('pack.json version must look like 1.0.0')
            elif field=='license' and value.lower() not in spdx:
                problems.append('pack.json license must be an spdx id, see PACKS.md')
            elif field=='homepage' and not value.startswith(('https://','http://')):
                problems.append('pack.json homepage must be a link')
            elif field in ('title','author') and not 1<=len(value)<=80:
                problems.append(f'pack.json {field} is 1 to 80 characters')
            elif field=='description' and not 1<=len(value)<=200:
                problems.append('pack.json description is 1 to 200 characters')
    return problems,clips

def packlist():
    width = max([len(name) for name in names]+[10])
    for name in names:
        info = manifest(name)
        mark = '*' if name==mode else ' '
        origin = 'local' if name in custom else 'system'
        level = '' if info['gain']==1 else f"  gain {info['gain']:g}"
        print(f'{mark} {name:{width}}  {origin}  {len(list((root/name).glob("*.wav"))):3} clips{level}')

def packreport(paths):
    bad = 0
    for path in paths:
        folder,tmp = unpacked(path)
        try:
            problems,clips = validate(folder)
            for problem in problems:
                print('problem',problem)
            print('ok' if not problems else 'needs work',Path(path).name if tmp else folder.name,f'{len(clips)} clips')
            if not problems and (folder/'pack.json').exists():
                info = meta(folder)
                print('title',info['title'])
                for field in ('author','license','description'):
                    if info[field]:
                        print(field,info[field])
        finally:
            if tmp:
                shutil.rmtree(tmp,ignore_errors=True)
        bad += bool(problems)
    require(not bad,'that pack would be rejected, fix the problems above')

def checked(folder):
    problems,clips = validate(folder)
    require(not problems,'that pack would be rejected:\n  '+'\n  '.join(problems))
    return clips

def metadata(info,name):
    data = {**info,'name':name}
    del data['declared']
    return json.dumps({k:v for k,v in data.items() if v},indent=2)+'\n'

def packexport(name,path=None):
    import zipfile
    name = sound(name)
    folder = root/name
    clips = checked(folder)
    info = manifest(name,len(clips))
    dest = Path(path).expanduser() if path else Path.cwd()/(name+'.yap')
    require(dest.suffix in ('.yap','.zip'),'use a .yap or .zip file name')
    with output(dest) as stage, zipfile.ZipFile(stage,'w',zipfile.ZIP_DEFLATED) as archive:
        archive.writestr('pack.json',metadata(info,name))
        for clip in clips:
            archive.write(clip,clip.name)
    print(dest.resolve())

def packinstall(source):
    import urllib.parse
    import urllib.request
    keep = None
    title = Path(urllib.parse.urlparse(source).path).stem.removesuffix('.tar')
    if re.match(r'https?://',source):
        suffix = Path(urllib.parse.urlparse(source).path).suffix.lower()
        require(suffix in ('.yap','.zip','.tar','.tgz','.gz'),
                'the link must end in .yap, .zip or .tar.gz')
        tmp = Path(tempfile.mkdtemp(dir=root))
        download = tmp/('pack'+suffix)
        try:
            with urllib.request.urlopen(source,timeout=30) as response:
                require(response.status==200,f'download failed, {response.status}')
                size = 0
                with open(download,'wb') as out:
                    while True:
                        block = response.read(65536)
                        if not block:
                            break
                        size += len(block)
                        require(size<=16*1024*1024,'that pack is too big')
                        out.write(block)
        except BaseException:
            shutil.rmtree(tmp,ignore_errors=True)
            raise
        keep = tmp
        source = download
    folder = tmp = None
    try:
        folder,tmp = unpacked(source)
        clips = checked(folder)
        info = meta(folder,title if folder==tmp else None)
        name = info['declared'] or re.sub('[^a-z0-9]+','-',info['title'].lower()).strip('-')
        require(0<len(name)<=60,'pick a better pack title, this one has no usable name')
        require(not name.startswith(('mx-','cherry-mx-')),'that name is reserved')
        require(name not in commands and name not in aliases,'that name collides with a yap command')
        require(not (root/name).exists() and name not in names,
                f'a sound called {name} is already installed, remove it with yap delete {name}')
        with tempfile.TemporaryDirectory(dir=root) as work:
            staged = Path(work)
            for count,clip in enumerate(clips):
                shutil.copyfile(clip,staged/f'{count}.wav')
            (staged/'pack.json').write_text(metadata(info,name))
            staged.rename(root/name)
    finally:
        if tmp:
            shutil.rmtree(tmp,ignore_errors=True)
        if keep:
            shutil.rmtree(keep,ignore_errors=True)
    if name not in custom:
        custom.append(name)
        names.append(name)
    save()
    print(f'installed {name} with {len(clips)} clips, use yap {name}')

def gitusername():
    if not shutil.which('git'):
        return ''
    result = subprocess.run(['git','config','user.name'],capture_output=True,text=True)
    return result.stdout.strip() if result.returncode==0 else ''

def gitrun(argv,cwd):
    result = subprocess.run(['git',*argv],cwd=cwd,capture_output=True,text=True)
    if result.returncode:
        lines = (result.stderr or result.stdout).strip().splitlines()
        sys.exit(lines[-1] if lines else 'git '+' '.join(argv)+' failed')
    return result.stdout

def editpr(title,body):
    import tempfile as temp
    editor = next((found for name in (os.environ.get('VISUAL'),os.environ.get('EDITOR'),'nano','vi','vim')
                   if name and (found := shutil.which(name))),None)
    require(editor,'set EDITOR to edit the pull request')
    handle,path = temp.mkstemp(prefix='yap-pr-',suffix='.md')
    os.close(handle)
    draft = Path(path)
    draft.write_text(title+'\n\n'+body)
    subprocess.run([editor,str(draft)],check=False)
    lines = draft.read_text().strip().splitlines()
    draft.unlink()
    if not lines:
        return title,body
    return lines[0].lstrip('#').strip() or title,'\n'.join(lines[1:]).strip()

def packsubmit(name,flag=''):
    name = sound(name)
    require(flag in ('','--dry-run'),'use yap pack submit <name> [--dry-run]')
    dry = flag=='--dry-run'
    folder = root/name
    clips = checked(folder)
    require(sys.stdin.isatty() or dry,'run yap pack submit in a terminal')
    repo = settings.get('packs_repo') or 'realcgcristi/yap'
    slug = re.sub('[^a-z0-9]+','-',name.lower()).strip('-')
    info = manifest(name,len(clips))
    author = info['author'] or gitusername() or 'anon'
    description = info['description'] or ('' if dry else input('one line about the pack: ').strip())
    require(description,'a registry pack needs a description, add one to pack.json')
    title = f'pack: {info["title"]}'
    license = spdx[info['license'].lower() or 'mit']
    info.update(author=author,license=license,description=description)
    facts = [f'- pack: {slug}',f'- author: {author}',f'- clips: {len(clips)}',f'- license: {license}']
    facts = ['- '+description]+facts
    body = '\n'.join(['adds a new pack to the registry.']+['']+facts+['',
                      'made with `yap pack export` and `yap pack submit`.'])
    while True:
        print()
        print(title)
        print()
        print(body)
        print()
        if dry:
            break
        answer = input('[enter] open the pr   [e] edit   [n] cancel: ').strip().lower()
        if answer.startswith('e'):
            title,body = editpr(title,body)
            continue
        if answer not in ('','y','yes'):
            print('cancelled, nothing was pushed')
            return
        break
    if dry:
        print(f'would open a pull request on {repo} adding packages/{slug} with {len(clips)} clips')
        return
    require(shutil.which('git'),'install git')
    require(shutil.which('gh'),'install the github cli, pacman -S github-cli')
    require(subprocess.run(['gh','auth','status'],capture_output=True).returncode==0,
            'run gh auth login first')
    login = subprocess.run(['gh','api','user','-q','.login'],capture_output=True,text=True,
                           check=True).stdout.strip()
    work = Path(tempfile.mkdtemp(dir=root))
    try:
        gitrun(['clone','--depth','1',f'https://github.com/{repo}',str(work/'repo')],root)
        tree = work/'repo'
        target = tree/'packages'/slug
        require(not target.exists(),f'{slug} is already in {repo}')
        target.mkdir(parents=True)
        for clip in clips:
            shutil.copyfile(clip,target/clip.name)
        (target/'pack.json').write_text(metadata(info,slug))
        branch = 'pack/'+slug
        gitrun(['checkout','-b',branch],tree)
        gitrun(['add','packages/'+slug],tree)
        gitrun(['commit','-m','pack: '+slug],tree)
        subprocess.run(['gh','repo','fork',repo,'--remote=false','--clone=false'],capture_output=True)
        name_only = repo.split('/')[-1]
        gitrun(['remote','add','fork',f'https://github.com/{login}/{name_only}.git'],tree)
        gitrun(['push','-u','fork',branch],tree)
        opened = subprocess.run(['gh','pr','create','--repo',repo,'--head',f'{login}:{branch}',
                                 '--title',title,'--body',body],cwd=tree,text=True)
        require(opened.returncode==0,'the branch is pushed, open the pull request on github')
    finally:
        shutil.rmtree(work,ignore_errors=True)
    print('thanks, your pack is on its way')

def packcmd(words):
    require(words,'use yap pack list, check, export, install or submit')
    action,*rest = words
    if action in ('list','ls'):
        require(not rest,'use yap pack list')
        packlist()
    elif action=='check':
        require(rest,'use yap pack check <folder|file> ...')
        packreport(rest)
    elif action=='export':
        require(1<=len(rest)<=2,'use yap pack export <name> [file]')
        packexport(rest[0],rest[1] if len(rest)>1 else None)
    elif action=='install':
        require(len(rest)==1,'use yap pack install <folder|file|url>')
        packinstall(rest[0])
    elif action=='submit':
        require(1<=len(rest)<=2,'use yap pack submit <name> [--dry-run]')
        packsubmit(rest[0],rest[1] if len(rest)>1 else '')
    else:
        sys.exit('use yap pack list, check, export, install or submit')

def main(args):
    global mode
    match args:
        case ['test',*words]:
            picked = test(words)
            if picked:
                mode = picked
                select(preview=True)
        case ['device',*args] if len(args)<=2:
            device(*args)
        case ['quiet',*args] if len(args)<=1:
            quiet(*args)
        case ['stats',*args] if len(args)<=1:
            stats(*args)
        case ['record',*words]:
            record(words)
        case ['delete',*words]:
            delete(words)
        case ['--json',*args]:
            packjson(args)
        case ['preview',name]:
            audition(name)
        case ['layout',*args] if len(args)<=2:
            layoutcmd(*args)
        case ['mouse',*args] if len(args)<=2:
            mousecmd(*args)
        case ['ui'] | ['tray']:
            uitool()
        case ['pack',*words]:
            packcmd(words)
        case ['fav']:
            print('\n'.join(favorites) or 'no favorites yet. press f in yap test')
        case ['fav','add'|'remove' as action,name]:
            favorite(name,action)
            print(name,'★' if name in favorites else 'removed')
        case ['fav',name]:
            favorite(name)
            print(name,'★' if name in favorites else 'removed')
        case ['random']:
            mode = pick(mode)
            select()
        case ['pitch']:
            print(settings.get('pitch',1))
        case ['pitch',value]:
            require(re.fullmatch(r'\d*\.?\d+',value) and .5<=float(value)<=2,'pitch range is 0.5 to 2')
            settings['pitch'] = float(value)
            live = control(251,int(round(float(value)*100)))
            save(not live)
            print(value+'x')
        case ['release']:
            print(settings.get('release','off'))
        case ['release',value]:
            if value=='off':
                settings.pop('release',None)
            else:
                settings['release'] = 'on' if value=='on' else sound(value)
            save()
            print(value)
        case ['mix']:
            print(settings.get('mix') or 'yap mix creamy 70 bamboo 30')
        case ['mix',*pairs]:
            require(len(pairs) in (4,6,8),'use two to four sounds, e.g. yap mix red 70 cat 30')
            levels = {}
            for name,value in zip(pairs[::2],pairs[1::2]):
                require(value.isdecimal() and 0<int(value)<=100,'weights must be 1 to 100')
                levels[sound(name)] = int(value)
            require(len(levels)*2==len(pairs),'choose distinct sounds')
            settings['mix'] = levels
            save(False)
            mode = 'mix'
            select()
        case ['app']:
            print('\n'.join(f'{k}  {v}' for k,v in apps.items()) or 'no app rules. try yap app konsole creamy')
        case ['app',app,value]:
            app = app.lower()
            require(re.fullmatch(r'[a-z0-9][a-z0-9_.-]*',app),'use a KWin resource class or desktop file name')
            if value=='off':
                apps.pop(app,None)
            else:
                problem = desktop()
                require(not problem,problem)
                apps[app] = sound(value)
            save()
            print(app,apps.get(app,'off'))
        case ['export',*paths] if len(paths)<=1:
            export(*paths)
        case ['update',*paths] if len(paths)<=1:
            update(*paths)
        case ['uninstall']:
            uninstall()
        case ['--complete',*words]:
            complete(words)
        case ['--play']:
            play()
        case []:
            listing()
        case ['--version'|'-V'|'version']:
            print('yap',version)
        case ['help'|'list'|'--help'|'-h']:
            listing()
        case ['list','variants']:
            listing(True)
        case ['doctor',*args] if len(args)<=1:
            doctor(*args)
        case ['bench',*words] if len(words)<=1:
            bench(*words)
        case ['setup']:
            setup()
        case ['off'|'shutup']:
            system('disable','--now')
        case ['mute']:
            system('stop')
            print('muted until you run yap unmute, select a pack or log in again')
        case ['unmute']:
            system('enable','--now')
        case ['import']:
            sys.exit('use yap import <folder>')
        case ['import',folder]:
            ingest(folder)
        case ['bind']:
            header = Path('/usr/include/linux/input-event-codes.h')
            if not header.exists():
                sys.exit('install linux-api-headers to rebind keys')
            header = header.read_text()
            for code,name in bindings.items():
                m = re.search(r'^#define\s+KEY_(\w+)\s+'+code+r'\s*$',header,re.M)
                print(m[1].lower() if m else code,name)
            if not bindings:
                print('no bindings')
        case ['unbind']:
            sys.exit('use yap unbind <key>')
        case ['unbind',k] | ['bind',k,'off']:
            bindings.pop(key(k),None)
            save()
            print(k,'default')
        case ['bind',k,name]:
            bindings[key(k)] = sound(name)
            save()
            print(k,sound(name))
        case ['volume',*values]:
            target = 'master'
            if values and not values[0].rstrip('%').lstrip('-+').isdigit():
                arg = values.pop(0)
                target = 'master' if arg=='master' else sound(arg)
            if values:
                n = values[0].removesuffix('%')
                require(len(values)==1 and n.isdecimal() and 0<=int(n)<=100,'use 0 to 100')
                volumes[target] = int(n)
                live = target=='master' and control(252,int(n))
                save(not live)
            print(f'{target} {volumes.get(target,100)}%')
        case ['typewriter',style]:
            mode = sound(style)
            require(mode in styles,'see yap list for switch styles')
            select()
        case [name]:
            mode = 'shuffle' if name=='shuffle' else sound(name)
            select()
        case _:
            sys.exit('see yap help')

def select(preview=False):
    plan()
    voice = root/'voice'
    value = f'YAP_MODE={mode}\n'
    unchanged = preview and voice.is_file() and voice.read_bytes()==value.encode()
    if not unchanged:
        write(voice,value)
    if portable:
        require(any(os.access(item['path'],os.R_OK) for item in devicepaths()),
                'no readable keyboard. run this file with setup to grant input access')
        print(f'{mode} · playing system-wide, ctrl-c to stop',flush=True)
        play()
        return
    if subprocess.run(['systemctl','--user','is-enabled','--quiet',service]).returncode:
        system('enable')
    if not unchanged or not active():
        system('restart')
    print(mode)

try:
    main(sys.argv[1:])
except (OSError,subprocess.SubprocessError) as error:
    sys.exit(str(error))

import ctypes
import hashlib
import os
from pathlib import Path
import sys
import tempfile
import zipfile

if sys.version_info < (3,10):
    sys.exit('yap needs python 3.10 or newer')
if os.uname().machine != 'x86_64':
    sys.exit('this build is for x86_64 linux')
args = sys.argv[1:] or ['test']
if args[0] not in ('test','setup','version','--version'):
    sys.exit('run without arguments to try sounds, or use test <sound>, setup or version')

if args[0]=='test':
    try:
        pw = ctypes.CDLL('libpipewire-0.3.so.0')
        ctypes.CDLL('libsndfile.so.1')
        import curses
    except (OSError,ImportError) as error:
        sys.exit(f'yap needs pipewire, libsndfile and python curses: {error}')
    pw.pw_get_library_version.restype = ctypes.c_char_p
    if tuple(map(int,pw.pw_get_library_version().split(b'-')[0].split(b'.'))) < (0,3,50):
        sys.exit('yap needs pipewire 0.3.50 or newer')

base = Path.home()/'.local/share/yap-portable'
base.mkdir(parents=True,mode=0o700,exist_ok=True)
with open(sys.argv[0],'rb') as file:
    prefix = base/hashlib.sha256(file.read()).hexdigest()
    if not prefix.exists():
        with tempfile.TemporaryDirectory(dir=base) as folder:
            stage = Path(folder)
            with zipfile.ZipFile(file) as archive:
                archive.extractall(stage)
            (stage/'lib/yap/typing').chmod(0o755)
            try:
                stage.rename(prefix)
            except OSError:
                if not prefix.is_dir():
                    raise

os.environ.update(YAP_PREFIX=str(prefix),YAP_HOME=str(base/'data'),YAP_PORTABLE='1')
os.execv(sys.executable,[sys.executable,'-I',str(prefix/'bin/yap'),*args])

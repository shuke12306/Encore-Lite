"""Transform the disposable, fixed revision in order Daily -> B -> A."""
from pathlib import Path
import hashlib
import shutil
import subprocess
import sys

here = Path(__file__).resolve().parent
root = here.parents[1] / 'build/pair-src'
shims = root / 'shims'
mobile = shims / 'mobile'
scroll = shims / 'missing/swiftui/Scrolling.swift'
meter = mobile / 'ChatMeter.m'
controls = shims / 'controls27/G16Controls.m'
pinned = '0eba9f62c9b2c1d74a50001b4d1ec549ecf8c39c'
base = 'e1e6c1232014e00620c76fb20bfb4dfdb15d0026'
settled = '562f2268b3dfa9beef8d24f9bb4903e0cb34660f'

def git(*args):
    return subprocess.check_output(['git', *args], cwd=root)

def replace(path, before, after):
    s = path.read_text()
    if s.count(before) != 1:
        raise ValueError((path, before, s.count(before)))
    path.write_bytes(s.replace(before, after).encode())

def mark_delivery():
    # Both paths pass through this callback and the followed() mutator.
    prefix = '@_silgen_name("encoreCPCount") private func cpDelivery(_ slot: UInt32)' + '\n'
    replace(scroll,'    mutating func followed(_ id: AnyHashable) {',
            '    mutating func followed(_ id: AnyHashable) {\n        cpDelivery(21)')
    line = '        return followTargets(content, type, anchor) { id, byUser in'
    replace(scroll, line, line + '\n            if byUser { cpDelivery(20) }')
    scroll.write_bytes(prefix.encode() + scroll.read_bytes())

mode, = sys.argv[1:]
assert git('rev-parse','HEAD').decode().strip() == pinned
assert Path(git('rev-parse','--show-toplevel').decode().strip()).resolve() == root.resolve()
if mode == 'Daily':
    assert git('diff','--name-only').decode().splitlines()==['shims/missing/swiftui/Scrolling.swift']
    assert git('hash-object',str(scroll)).decode().strip()==settled
    assert not meter.exists()
    # Leave UIKit in charge of navigation, tool and search bars for AG.
    # Keep the upstream menu, button and sheet installers in every variant.
    replace(controls, '        G16InstallBars();',
            '''        if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.google.Antigravity"])
            G16InstallBars();''')
    for name in ('ComposerAssist.m', 'FocusClock.h'):
        assert not (mobile/name).exists()
        shutil.copyfile(here/name, mobile/name)
elif mode == 'B':
    assert not meter.exists() and (mobile/'ComposerAssist.m').read_bytes()==(here/'ComposerAssist.m').read_bytes()
    subprocess.run([sys.executable,here/'instrument.py',root,'--071'],check=True)
    mark_delivery()
    (root/'build/measured-scroll.sha').write_text(hashlib.sha256(scroll.read_bytes()).hexdigest())
elif mode == 'A':
    # The two measured libraries differ only in scroll delivery and file name.
    assert hashlib.sha256(scroll.read_bytes()).hexdigest()==(root/'build/measured-scroll.sha').read_text()
    assert git('rev-parse','HEAD:shims/missing/swiftui/Scrolling.swift').decode().strip()==base
    replace(meter,'encore-071-b-%u.csv','encore-071-a-%u.csv')
    scroll.write_bytes(git('show','HEAD:shims/missing/swiftui/Scrolling.swift'))
    mark_delivery()
else:
    raise SystemExit('expected Daily, B or A')
print(mode, 'base', pinned, 'delivery', base if mode=='A' else settled)

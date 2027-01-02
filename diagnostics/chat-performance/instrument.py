"""Apply numeric counters to a disposable checkout of the pinned B build."""
import hashlib
from pathlib import Path
import re
import shutil
import subprocess
import sys

root = Path(sys.argv[1]).resolve()
src = Path(__file__).resolve().parent
assert (root / 'shims').is_dir()
revision = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=root, text=True).strip()
if revision == '0eba9f62c9b2c1d74a50001b4d1ec549ecf8c39c':
    assert sys.argv[2:] == ['--071']
else:
    assert revision in {'83d7190e1152741409eb5e281f63abceb79ee239', '0e5d4c72e355518f6ed4ed6cc52ce3edb7206c33'}
    assert sys.argv[2:] != ['--071']
def change(name, edits, prefix=''):
    path = root / 'shims' / name
    text = path.read_text()
    for old, new in edits:
        if text.count(old) != 1:
            raise ValueError((name, old, text.count(old)))
        text = text.replace(old, new)
    path.write_bytes((prefix + text).encode())

scroll = (root / 'shims/missing/swiftui/Scrolling.swift').read_bytes()
assert hashlib.sha1(b'blob ' + str(len(scroll)).encode() + b'\0' + scroll).hexdigest() == '562f2268b3dfa9beef8d24f9bb4903e0cb34660f'
for name in ('Stats.h', 'ChatMeter.m'):
    shutil.copyfile(src / name, root / 'shims/mobile' / name)
if sys.argv[2:] == ['--focus']:
    for name in ('FocusMeter.inc', 'FocusClock.h'):
        shutil.copyfile(src / name, root / 'shims/mobile' / name)
    change('mobile/ChatMeter.m', [], '#define ENCORE_CHAT_FOCUS 1\n')
    # Reuse the same representable classification as the upstream sizing fix.
    change('subviews/RepresentableTracking.swift', [
        ('            originalUpdate(uiView, context: context)', """            originalUpdate(uiView, context: context)
            if original.size != nil && isFitted(Self.self) {
                cpComposer(Unmanaged.passUnretained(uiView).toOpaque())
            }""")
    ], '@_silgen_name("encoreCPComposer") private func cpComposer(_ view: UnsafeMutableRawPointer)\n')
elif sys.argv[2:] == ['--071']:
    shutil.copyfile(src / 'Trial071.inc', root / 'shims/mobile/Trial071.inc')
    change('mobile/ComposerAssist.m', [], '#define ENCORE_MEASURE_COMPOSER 1\n')
    change('mobile/ChatMeter.m', [
        ('encore-chat-v3-%u.csv', 'encore-071-b-%u.csv'),
        ('static Geometry old;', 'static Geometry old;\n#include "Trial071.inc"'),
        ('if (w.isKeyWindow) scan(w, 0, &budget, &area, &best);',
         '''if (w.isKeyWindow) {
                    unsigned left=48;
                    measureNav(w.rootViewController,w,0,&left);
                    scan(w, 0, &budget, &area, &best);
                }''')
    ])
    change('mobile/Stats.h', [
        ('M(targetUs)', 'M(targetUs) M(idEvents) M(idWrites) M(navSamples) M(navPushed) '
                        'M(navBackItem) M(navSearch) M(navMismatch) M(navTransition)')
    ])
elif sys.argv[2:]:
    raise SystemExit('expected --focus or no extra argument')
slots = re.findall(r'M\((\w+)\)', (root / 'shims/mobile/Stats.h').read_text())
assert len(set(slots)) == len(slots) == (28 if sys.argv[2:] == ['--071'] else 20)
prefix = '''
@_silgen_name("encoreCPCount") private func cpMark(_ i: UInt32)
@_silgen_name("encoreCPBegin") private func cpStart() -> UInt64
@_silgen_name("encoreCPEnd") private func cpEnd(_ i: UInt32, _ start: UInt64)
private enum CP: UInt32 {
    case ''' + ', '.join(slots) + '''
    func count() { cpMark(rawValue) }
    func elapsed(_ start: UInt64) { cpEnd(rawValue, start) }
}
'''
def before(key, line):
    return line, line[:len(line)-len(line.lstrip())] + 'CP.' + key + '.count()\n' + line

change('observation/ObservationRegistrar.swift', [
    before('writes', '    let views = extent.readers.withCriticalRegion { $0.removeValue(forKey: keyPath) }'),
    before('scheduled', '  let enqueue = pendingViews.withCriticalRegion { pending in'),
    before('batches', '      let ticket = RefreshTicket()'),
    before('retries', '      refreshBatch(stale, ticket: ticket, delays: Array(delays.dropFirst()))'),
    ('  for view in Set(batch.map(\\.view)) { refreshReader(view) }',
     '''  let cpTime = cpStart()
  for view in Set(batch.map(\\.view)) { CP.readers.count(); refreshReader(view) }
  CP.readerUs.elapsed(cpTime)'''),
    ('contains(where: isShown) { windowChange() }', 'contains(where: isShown) { CP.fallbacks.count(); windowChange() }')
], prefix)
change('subviews/MobileWindow.swift', [
    ('public func encoreWindowChange() {', 'public func encoreWindowChange() {\n    CP.windowRequests.count()'),
    ('        generation &+= 1', '''        CP.windowBuilds.count()
        let cpTime = cpStart()
        defer { CP.windowUs.elapsed(cpTime) }
        generation &+= 1''')
], prefix)
change('subviews/ScrollTargets.swift', [
    ('    func front(_ anchor: UnitPoint?) -> AnyHashable? {',
     '''    func front(_ anchor: UnitPoint?) -> AnyHashable? {
        CP.targetSearches.count()
        let cpTime = cpStart()
        defer { CP.targetUs.elapsed(cpTime) }'''),
    ('        if isEnabled, let targets, let stack = content as? any TargetStack',
     '        let _ = CP.targetBodies.count()\n        if isEnabled, let targets, let stack = content as? any TargetStack')
], prefix)
change('mobile/HostingLayout.m', [
    ('                if (state->total >= frameLimit) {', '                if (state->total >= frameLimit) {\n                    encoreCPCount(cp_deferred);'),
    ('                if (state->passes >= stableLimit) {', '                if (state->passes >= stableLimit) {\n                    encoreCPCount(cp_deferred);'),
    ('        original(view, selector);\n    });', '''        bool measure = isLayout && state && state->wrapper == cls;
        uint64_t t = measure ? encoreCPBegin() : 0;
        original(view, selector);
        if (t) { encoreCPEnd(cp_layoutUs, t); encoreCPCount(cp_rootLayouts); }
    });''')
], '#include "Stats.h"\n')
change('mobile/HostingNudge.m', [
    ('            nudge(&now);', '''            uint64_t t = encoreCPBegin();
            nudge(&now);
            if (t) { encoreCPEnd(cp_nudgeUs, t); encoreCPCount(cp_nudges); }''')
], '#include "Stats.h"\n')
print("Applied counters to pinned B. No changes to scroll delivery.")

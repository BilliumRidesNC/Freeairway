"""Android IV-2 checks. Only for a clean, disposable GitHub-hosted emulator."""
import csv
import hashlib
import io
import json
import math
import os
from pathlib import Path
import re
import subprocess as sp
import time
import traceback
import zipfile

from PIL import Image, ImageOps

app = 'com.billium.freeairway'
apk = Path('candidate/FreeAirway-223E-7901.apk')
nc = 'assets/flutter_assets/assets/data/packs/NC.json'
out = Path('evidence')
plan_key = 'freeairway_aircraft_planning_v1'
route_key = 'freeairway_route_bundle_v2'
store = 'files/datastore/FlutterSharedPreferences.preferences_pb'
profile = dict(name='Ground Test', id='test', source='fixture', ktas=120, gph=10,
               usableGal=50, taxiGal=0, extraClimbGal=0, otherGal=0, reserveMinutes=30)
planning = dict(version=1, book=dict(version=1, profiles=[profile], activeId='test'),
                ktas=120, gph=12, origin='navlogOverride')


def run(*args, data=None):
    return sp.check_output(args, input=data, timeout=120)


def adb(*args, **kwargs):
    return run('adb', *map(str, args), **kwargs)


def shell(*args):
    return adb('shell', *args).decode().strip()


def need(ok, why):
    if not ok:
        raise RuntimeError(why)


# DataStore Preferences proto. Map entries are length-delimited. String is
# Value field 5 and boolean is field 1. Only create synthetic app records.
def varint(n):
    return bytes([n]) if n < 128 else bytes([128 | (n & 127)]) + varint(n >> 7)


def field(number, value):
    return varint(number * 8 + 2) + varint(len(value)) + value


def prefs(values):
    result = b''
    for key, value in values.items():
        val = b'\x08\x00' if value is False else field(5, json.dumps(value).encode())
        result += field(1, field(1, key.encode()) + field(2, val))
    return result


def fields(data):
    stream = io.BytesIO(data)

    def read():
        num = 0
        for shift in range(0, 70, 7):
            byte = stream.read(1)[0]
            num += (byte & 127) << shift
            if byte < 128:
                return num
        raise ValueError('bad varint')

    while stream.tell() < len(data):
        tag = read()
        need(tag % 8 == 2, 'unexpected DataStore field')
        yield tag >> 3, stream.read(read())


def saved():
    data = adb('exec-out', 'run-as', app, 'cat', store)
    result = {}
    for _, raw in fields(data):
        m = dict(fields(raw))
        key = m[1].decode()
        if key in [plan_key, route_key]:
            result[key] = json.loads(dict(fields(m[2]))[5])
    return result


def seed(plan):
    shell('am force-stop', app)
    shell('run-as', app, 'mkdir -p files/datastore')
    records = {plan_key: plan, route_key: route, 'freeairway_online_v1': False}
    raw = prefs(records)
    adb('shell', '-T', 'run-as', app, 'tee', store, data=raw)
    need(saved()[route_key] == route, 'route fixture did not persist')


def launch():
    shell('am force-stop', app)
    print(shell('am start -W -n', app + '/.MainActivity'))
    time.sleep(9)


def tap(x, y):
    shell('input tap', int(x), int(y))
    time.sleep(.8)


def screen(name, psm=11):
    raw = adb('exec-out', 'screencap', '-p')
    (out / (name + '.png')).write_bytes(raw)
    im = Image.open(io.BytesIO(raw)).convert('L')
    im = ImageOps.invert(im.point(lambda p: min(255, max(0, (p-46)*2))))
    dst = io.BytesIO()
    im.save(dst, 'PNG')
    tsv = run('tesseract', 'stdin', 'stdout', '--psm', str(psm), 'tsv',
              data=dst.getvalue()).decode()
    words = [(r['text'].lower(), int(r['left']) + int(r['width'])//2,
              int(r['top']) + int(r['height'])//2)
             for r in csv.DictReader(io.StringIO(tsv), delimiter='\t', quoting=csv.QUOTE_NONE)
             if r.get('text','').strip()]
    print(name, ' '.join(f'{w}@{x},{y}' for w,x,y in words))
    return words


def pos(words, text, min_y=0, max_y=2400):
    return next(((x,y) for w,x,y in words if text in w and min_y < y < max_y), None)


def tab(words, name):
    target = next(((x,y) for w,x,y in words if w=='airport' and x>860 and y>1110), None)
    if not target:
        target = pos(words, 'navlog', 1200)
    need(target, 'no tab bar')
    tap({'fuel': 661, 'navlog': 415, 'route': 165}[name], target[1])
    return target[1]


def expand(name):
    small = screen(name+'-strip')
    # A slow boot can leave a launcher dialog above the app. Never dismiss
    # an app ANR. Only act on an identified system launcher overlay.
    for n in range(2):
        if not (pos(small, 'launcher') and pos(small,'responding') and pos(small,'close')):
            break
        tap(*pos(small,'close'))
        time.sleep(3)
        small = screen(name+'-strip-retry'+str(n))
    dist = pos(small, 'dist', 1650) or pos(small, 'still', 1650)
    tap(520, dist[1]+16 if dist else 2220)
    return screen(name+'-route')


def migration():
    seed(planning)
    launch()
    words = expand('v1')
    tab(words, 'navlog')
    nav = screen('v1-navlog')
    print('DataStore after first start', saved())
    check_plan(2, 'reviewRequired')
    need(pos(nav, 'unconfirmed') or pos(nav, 'withheld'), 'review message missing')
    tab(nav, 'fuel')
    fuel = screen('v1-fuel')
    need(not pos(fuel, '34.01'), 'unconfirmed fuel total present')
    tab(fuel, 'navlog')
    words = screen('before-confirm')
    confirm = next(((x,y) for w,x,y in words if w.strip('(')=='confirm' and 105<x<205 and y>1650), (290,1715))
    tap(*confirm)
    if saved()[plan_key]['origin'] == 'reviewRequired':
        for y_try in (1740, 1775, 1705, 1800, 1660):
            tap(510, y_try)
            if saved()[plan_key]['origin'] == 'navlogOverride':
                break
    time.sleep(1)
    screen('confirmed')
    check_plan(2, 'navlogOverride')
    launch()
    words = expand('restart')
    check_plan(2, 'navlogOverride')
    tab(words, 'fuel')
    screen('confirmed-fuel')
    shell('input swipe 820 2110 820 1520 410')
    time.sleep(.8)
    totals = screen('confirmed-totals')
    need(pos(totals, '34.01'), 'expected 34.01 after restart')
    print('PASS v1 upgrade and confirmed restart')


def check_plan(version, origin):
    record = saved()
    print('persisted', record)
    need(record[plan_key] == dict(planning, version=version, origin=origin),
         'wrong planning record')
    need(record[route_key] == route, 'saved route changed')


def frames():
    # Use the confirmed record, with no changes to the signed APK.
    # This test is independent even if the migration interaction failed.
    seed(dict(planning, version=2))
    launch()
    words = expand('trace')
    tab(words, 'navlog')
    nav = screen('trace-inputs')
    y = pos(nav, 'airport', 1200)[1]
    wind = pos(nav, 'from', 1570) or pos(nav, 'speed', 1570)
    need(wind, 'wind fields not visible')
    for x, value in [(240,270),(820,20)]:
        tap(x, wind[1])
        shell('input text', value)
        time.sleep(.6)
        # BACK can leave the activity when the emulator uses a hardware keyboard.
        shell('input keyevent KEYCODE_ENTER')
        time.sleep(1)
        if value == 270:
            direction = screen('trace-direction')
            wind = pos(direction, 'speed', 1100) or wind
    current = screen('trace-wind')
    wind_set = bool(pos(current,'applied') and pos(current,'270') and pos(current,'20',1500))
    gesture = ('input swipe 810 2100 810 1480 550; sleep .35; '
               'input swipe 810 1480 810 2100 550; sleep .35; '
               f'input tap 660 {y}; sleep .4; input tap 415 {y}; sleep .4')
    shell(gesture)
    screen('warmed')
    need(app in shell('dumpsys activity activities'), 'activity unavailable')
    config = b"""buffers { size_kb: 32768 fill_policy: RING_BUFFER }
data_sources { config { name: "android.surfaceflinger.frametimeline" } }
data_sources { config { name: "linux.process_stats" process_stats_config { scan_all_processes_on_start: true } } }
duration_ms: 25000
"""
    trace = '/data/misc/perfetto-traces/iv2.pftrace'
    print(adb('shell','-T','perfetto','--background-wait','--txt','-c','-','-o',trace,data=config))
    start = time.monotonic()
    for _ in range(5):
        shell(gesture)
    time.sleep(max(0, 27 - (time.monotonic()-start)))
    local = str(out/'android.pftrace')
    adb('pull', trace, local)
    screen('after-trace')
    # Cross-check presentation cadence separately during continuous scroll.
    import shlex
    layers = shell('dumpsys SurfaceFlinger --list').splitlines()
    (out/'layers.txt').write_text('\n'.join(layers))
    layers = [l for l in layers if 'SurfaceView' in l and app in l]
    print('Flutter layer candidates', layers)
    swipe = 'input swipe 810 2100 810 1480 1700'
    for i in range(3):
        shell('dumpsys SurfaceFlinger --latency-clear')
        shell(swipe)
        time.sleep(.2)
        for k, layer in enumerate(layers):
            data = shell('dumpsys SurfaceFlinger --latency '+shlex.quote(layer))
            (out/f'surface-{i}-{k}.txt').write_text(data)
        if not i:
            screen('scroll-legs')
        shell('input swipe 810 1480 810 2100 400')
        time.sleep(.8)
    from perfetto.trace_processor import TraceProcessor
    with TraceProcessor(trace=local) as tp:
        rows = [vars(r) for r in tp.query("""
            SELECT ts, dur, layer_name, jank_type, present_type, on_time_finish, process.name AS package
            FROM actual_frame_timeline_slice JOIN process USING (upid)
            WHERE dur > 0 ORDER BY ts
        """)]
    (out/'frames.json').write_text(json.dumps(rows, indent=2))
    print('FrameTimeline layers', set(r['layer_name'] for r in rows))
    flutter = [r for r in rows if 'SurfaceView' in (r['layer_name'] or '') and
               (app == r['package'] or app in r['layer_name'])]
    times = sorted(r['dur']/1e6 for r in flutter)
    need(len(times) >= 60, 'insufficient Flutter surface frames')
    print('FrameTimeline Flutter surface, total frames', len(times),
          'ms p50/p95/max', times[len(times)//2], times[math.ceil(.95*len(times))-1], times[-1])
    from collections import Counter
    print('Jank classes', Counter(r['jank_type'] for r in flutter))
    print('Presentation', Counter(r['present_type'] for r in flutter))
    need(wind_set, 'manual wind must be confirmed')
    print('Timing evidence requires review. Debug emulator, software GPU.')


def bad_pack():
    # Keep signed production bytes intact. Only test rebuilds use a disposable key.
    tools = Path(os.environ['ANDROID_HOME'])/'build-tools'
    sdk = sorted(p for p in tools.iterdir() if (p/'apksigner').exists())[-1]
    run('keytool','-genkeypair','-keystore','temp.jks','-storepass','android',
        '-keypass','android','-alias','test','-keyalg','RSA','-validity','2','-dname','CN=Fixture')
    for label in ['invalid','recovered']:
        with zipfile.ZipFile(apk) as src, zipfile.ZipFile('fixture.zip','w') as dst:
            for entry in src.infolist():
                if re.match(r'META-INF/[^/]+\.(SF|RSA|DSA|EC|MF)$', entry.filename, re.I):
                    continue
                data = src.read(entry)
                if entry.filename == nc and label == 'invalid':
                    pack = json.loads(data)
                    point = next(p for p in pack['waypoints'] if p['id']=='KILM')
                    point['lat'] = 91
                    data = json.dumps(pack).encode()
                dst.writestr(entry, data)
        run(sdk/'zipalign','-f','-p','4','fixture.zip','fixture.apk')
        run(sdk/'apksigner','sign','--ks','temp.jks','--ks-pass','pass:android','fixture.apk')
        if label == 'invalid':
            adb('uninstall', app)
        print(adb('install','-r','fixture.apk'))
        if label == 'invalid':
            seed(dict(planning, version=2))
        launch()
        words = expand(label)
        check_plan(2, 'navlogOverride')
        tab(words, 'fuel')
        fuel = screen(label+'-fuel')
        shell('input swipe 820 2110 820 1520 410')
        time.sleep(.8)
        totals = screen(label+'-totals')
        if label == 'invalid':
            warnings = bool(pos(words,'packs') and pos(words,'restored'))
            print('Pack warning OCR:', warnings)
            suppressed = bool(pos(fuel+totals,'partial') or pos(fuel+totals,'required'))
            need(not pos(words,'280.1') and not pos(totals,'34.01'), 'unexpected numeric totals')

        else:
            need(warnings and suppressed, 'check capture for pack warning and fuel suppression')
            need(pos(words,'280.1') and pos(totals,'34.01'), 'saved route did not recover')
        check_plan(2, 'navlogOverride')
        print('Captured device evidence',label)


if __name__ == '__main__':
    need(os.getenv('GITHUB_ACTIONS') == 'true' and os.getenv('RUNNER_ENVIRONMENT') == 'github-hosted'
         and shell('getprop ro.kernel.qemu') == '1' and not shell('pm list packages',app),
         'requires a clean hosted Android emulator')
    need(hashlib.sha256(apk.read_bytes()).hexdigest() ==
         'd642f2fd70a607660e7e2427b9cc67baa36e33a0c52a135934e8a0a45b758809', 'wrong build')
    with zipfile.ZipFile(apk) as src:
        fixes = {p['id']:p for p in json.loads(src.read(nc))['waypoints']}
    route = dict(version=2, snapshot=None, points=[
        dict(id=i, lat=fixes[i]['lat'], lon=fixes[i]['lon'], vor=False)
        for i in ['KHBI','KILM','KFFA']])
    print(shell('wm size 1080x2400'),shell('wm density 360'))
    print(shell('settings put secure show_ime_with_hard_keyboard 0'))
    print(adb('install', apk))
    time.sleep(8)
    failures = []
    for test in [migration, frames, bad_pack]:
        try:
            test()
        except Exception:
            failures.append(test.__name__)
            traceback.print_exc()
            (out/(test.__name__+'.png')).write_bytes(adb('exec-out','screencap','-p'))
            print(shell('run-as',app,'ls -l files/datastore'))
            (out/(test.__name__+'.log')).write_bytes(adb('logcat','-d','-t','300'))
    need(not failures, str(failures))

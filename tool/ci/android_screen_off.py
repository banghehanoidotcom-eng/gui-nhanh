#!/usr/bin/env python3
"""Kiểm thử trên máy ảo Android: tắt màn hình + ép vào chế độ Doze trong lúc Gửi Nhanh đang nhận tệp.

Máy chạy CI đóng vai bên gửi (giao thức LocalSend v2), gửi chậm một tệp 40 MB qua mạng ảo của máy ảo
(không qua localhost, vì Android không chặn mạng localhost khi Doze). Giữa chừng: tắt màn hình, rút sạc,
ép Doze. Bản mới phải nhận đủ tệp; bản cũ (nếu có) chỉ chạy để so sánh.

Chỉ dùng thư viện chuẩn Python. Gọi: python3 android_screen_off.py --apk GuiNhanh.apk [--old-dir old]
"""
import argparse
import base64
import glob
import http.client
import json
import os
import subprocess
import sys
import threading
import time
import uuid

PKG = 'com.guinhanh.gui_nhanh'
GUEST_PORT = 53317
HOST_PORT = 53318
API = '/api/localsend/v2'
BIG_SIZE = 40 * 1024 * 1024
RATE = 1024 * 1024  # byte/giây: đủ chậm để màn hình tắt + Doze xảy ra giữa chừng
STALL_TIMEOUT = 30  # giây không gửi được byte nào -> coi là đứng
LOG_DIR = 'e2e-logs'

# Ảnh JPEG 16x16 để kiểm tra luôn việc ảnh vào Thư viện.
JPG = base64.b64decode(
    '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAYEBQYFBAYGBQYHBwYIChAKCgkJChQODwwQFxQYGBcUFhYaHSUfGhsjHBYWICwgIyYnKSopGR8tMC0o'
    'MCUoKSj/2wBDAQcHBwoIChMKChMoGhYaKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCj/wAARCAAQABAD'
    'ASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKB'
    'kaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZ'
    'mqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQF'
    'BgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5'
    'OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX'
    '2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwCpRRRXxh+sn//Z'
)


def log(msg):
    print(f'[{time.strftime("%H:%M:%S")}] {msg}', flush=True)


def adb(*args, timeout=90):
    try:
        r = subprocess.run(['adb', *args], capture_output=True, text=True, timeout=timeout)
        return (r.stdout or '') + (r.stderr or '')
    except subprocess.TimeoutExpired:
        return '(adb timeout)'


def sh(cmd, timeout=90):
    return adb('shell', cmd, timeout=timeout)


def save_log(name, text):
    os.makedirs(LOG_DIR, exist_ok=True)
    with open(os.path.join(LOG_DIR, name), 'w', encoding='utf-8') as f:
        f.write(text)


def request(method, path, body=None, timeout=10):
    c = http.client.HTTPConnection('127.0.0.1', HOST_PORT, timeout=timeout)
    try:
        headers = {}
        if body is not None:
            body = json.dumps(body).encode()
            headers['Content-Type'] = 'application/json'
        c.request(method, path, body=body, headers=headers)
        r = c.getresponse()
        return r.status, r.read()
    finally:
        c.close()


def wait_info(seconds=90):
    end = time.time() + seconds
    while time.time() < end:
        try:
            status, data = request('GET', f'{API}/info', timeout=5)
            if status == 200:
                return json.loads(data)
        except Exception:
            pass
        time.sleep(2)
    return None


def setup_network():
    """Chuyển cổng máy chạy CI -> máy ảo qua mạng ảo (không phải localhost của máy ảo)."""
    log('redir: ' + adb('emu', 'redir', 'add', f'tcp:{HOST_PORT}:{GUEST_PORT}').strip())
    log('redir list: ' + adb('emu', 'redir', 'list').strip().replace('\n', ' | '))


def network_summary():
    text = sh('dumpsys connectivity')
    keep = [ln.strip()[:160] for ln in text.splitlines()
            if 'Active default network' in ln or ('NetworkAgentInfo{' in ln and 'network{' in ln)]
    return ' | '.join(keep[:6]) or '?'


def wake_screen():
    sh('input keyevent KEYCODE_WAKEUP')
    sh('wm dismiss-keyguard')
    sh('input keyevent 82')


def restore_power():
    sh('dumpsys deviceidle unforce')
    sh('dumpsys battery reset')
    wake_screen()


def enable_auto_accept():
    """Bật "Tự động nhận" bằng quyền root của máy ảo (ghi đè nội dung, giữ chủ sở hữu/nhãn SELinux của tệp)."""
    path = f'/data/user/0/{PKG}/files/settings.json'
    raw = sh(f'cat {path}').strip()
    try:
        cfg = json.loads(raw)
    except Exception:
        log(f'Không đọc được settings.json: {raw[:200]}')
        return False
    cfg['autoAccept'] = True
    with open('/tmp/gn_settings.json', 'w', encoding='utf-8') as f:
        json.dump(cfg, f)
    adb('push', '/tmp/gn_settings.json', '/data/local/tmp/gn_settings.json')
    sh(f'cat /data/local/tmp/gn_settings.json > {path}')
    ok = '"autoAccept":true' in sh(f'cat {path}').replace(' ', '')
    log(f'Bật tự động nhận: {"được" if ok else "KHÔNG được"}')
    return ok


def section(text, header, max_lines=40):
    """Các dòng ngay sau tiêu đề (ví dụ 'Wake Locks: size=2') tới dòng trống."""
    lines = text.splitlines()
    for i, ln in enumerate(lines):
        if ln.strip().startswith(header):
            out = []
            for nxt in lines[i + 1:i + 1 + max_lines]:
                if not nxt.strip():
                    break
                out.append(nxt)
            return '\n'.join(out)
    return None


def fgs_on():
    return 'isForeground=true' in sh(f'dumpsys activity services {PKG}')


def snapshot(prefix):
    services = sh(f'dumpsys activity services {PKG}')
    power = sh('dumpsys power')
    idle = sh('dumpsys deviceidle')
    notif = sh('cmd notification list')
    wifi = sh('dumpsys wifi')
    for name, text in (('services', services), ('power', power), ('deviceidle', idle),
                       ('notification', notif), ('wifi', wifi)):
        save_log(f'{prefix}-{name}.txt', text)
    state = next((ln.strip() for ln in idle.splitlines() if ln.strip().startswith('mState=')), '?')
    held = section(power, 'Wake Locks: size=') or ''
    wifi_held = section(wifi, 'Locks held:')
    return {
        'foreground_service': 'isForeground=true' in services,
        'wake_lock': 'GuiNhanh:transfer' in held,
        'wifi_lock': None if wifi_held is None else 'GuiNhanh:transfer' in wifi_held,
        'notification': f'|{PKG}|4318|' in notif,
        'process': sh(f'pidof {PKG}').strip() or None,
        'doze': state,
    }


def print_logcat(since):
    """In nhật ký hệ thống liên quan tới app từ thời điểm `since` (định dạng MM-DD HH:MM:SS.mmm)."""
    text = adb('logcat', '-d', '-v', 'time', '-T', since, timeout=60)
    keys = ('GuiNhanh', 'gui_nhanh', 'guinhanh', 'flutter', 'AndroidRuntime', 'FATAL', 'TransferService',
            'TOP_SLEEPING', 'DeviceIdle', 'NetworkPolicy', 'lowmemorykiller', 'InetDiag', 'Destroyed',
            'ConnectivityService', 'NetworkAgent', 'Linger', 'linger', 'EthernetTracker', 'WifiClientModeImpl',
            'DcNetworkAgent', 'teardown', 'Teardown', 'disconnect')
    noise = ('freezing', 'unfroze', 'MediaProvider', 'BrdcstRcvrMsgr')
    lines = [ln for ln in text.splitlines() if any(k in ln for k in keys) and not any(k in ln for k in noise)]
    log(f'--- logcat ({len(lines)} dòng liên quan, in tối đa 200 dòng cuối) ---')
    for ln in lines[-200:]:
        print('   ' + ln)
    print('--- hết logcat ---', flush=True)


class Upload(threading.Thread):
    def __init__(self, sid, fid, token, size, rate):
        super().__init__(daemon=True)
        self.sid, self.fid, self.token, self.size, self.rate = sid, fid, token, size, rate
        self.sent = 0
        self.result = None

    def run(self):
        path = f'{API}/upload?sessionId={self.sid}&fileId={self.fid}&token={self.token}'
        c = http.client.HTTPConnection('127.0.0.1', HOST_PORT, timeout=STALL_TIMEOUT)
        chunk = bytes(range(256)) * 256  # 64 KB
        try:
            c.putrequest('POST', path)
            c.putheader('Content-Type', 'application/octet-stream')
            c.putheader('Content-Length', str(self.size))
            c.endheaders()
            t0 = time.time()
            while self.sent < self.size:
                n = min(len(chunk), self.size - self.sent)
                c.send(chunk[:n])
                self.sent += n
                if self.rate:
                    wait = self.sent / self.rate - (time.time() - t0)
                    if wait > 0:
                        time.sleep(wait)
            r = c.getresponse()
            r.read()
            self.result = f'HTTP {r.status}'
        except Exception as e:  # socket.timeout = bên nhận ngừng nhận dữ liệu
            self.result = f'lỗi: {type(e).__name__}: {e}'
        finally:
            c.close()


def run_case(label, apk, screen_off=True):
    log(f'===== {label}: {apk} (tắt màn hình + Doze: {screen_off}) =====')
    report = {'label': label}
    sh(f'pm uninstall {PKG}')
    log('cài: ' + adb('install', '-r', '-g', apk, timeout=240).strip().splitlines()[-1])
    wake_screen()
    sh(f'am start -W -n {PKG}/.MainActivity')
    if not wait_info():
        report['result'] = 'app không mở được cổng nhận'
        return report
    sh(f'am force-stop {PKG}')
    report['auto_accept'] = enable_auto_accept()
    wake_screen()
    sh(f'am start -W -n {PKG}/.MainActivity')
    info = wait_info()
    log(f'thông tin máy nhận: {info}')
    if not info:
        report['result'] = 'app không mở lại được'
        return report
    time.sleep(3)

    tag = f'{label}_{uuid.uuid4().hex[:6]}'
    big_name, jpg_name = f'gn_{tag}.bin', f'gn_{tag}.jpg'
    body = {
        'info': {'alias': 'May CI', 'version': '2.1', 'deviceModel': 'CI', 'deviceType': 'headless',
                 'fingerprint': uuid.uuid4().hex, 'port': 53317, 'protocol': 'http', 'download': False},
        'files': {
            'img': {'id': 'img', 'fileName': jpg_name, 'size': len(JPG), 'fileType': 'image/jpeg'},
            'big': {'id': 'big', 'fileName': big_name, 'size': BIG_SIZE, 'fileType': 'application/octet-stream'},
        },
    }
    status, data = request('POST', f'{API}/prepare-upload', body, timeout=60)
    log(f'prepare-upload: {status} {data[:200]!r}')
    if status != 200:
        report['result'] = f'prepare-upload {status}'
        return report
    prep = json.loads(data)
    sid, tokens = prep['sessionId'], prep['files']

    c = http.client.HTTPConnection('127.0.0.1', HOST_PORT, timeout=30)
    c.request('POST', f'{API}/upload?sessionId={sid}&fileId=img&token={tokens["img"]}', body=JPG,
              headers={'Content-Type': 'image/jpeg'})
    r = c.getresponse()
    r.read()
    c.close()
    log(f'gửi ảnh: HTTP {r.status}')

    since = sh('date +"%m-%d %H:%M:%S.000"').strip()
    up = Upload(sid, 'big', tokens['big'], BIG_SIZE, RATE)
    up.start()
    while up.is_alive() and up.sent < 4 * 1024 * 1024:
        time.sleep(0.2)
    t_off = None
    if screen_off:
        t_off = sh('date +"%m-%d %H:%M:%S.000"').strip()
        log(f'đã gửi {up.sent >> 20} MB -> TẮT MÀN HÌNH')
        sh('input keyevent KEYCODE_SLEEP')
        time.sleep(2)
        log('rút sạc + ép Doze: ' + sh('dumpsys battery unplug; dumpsys deviceidle enable; '
                                      'dumpsys deviceidle force-idle').strip().replace('\n', ' | '))
    time.sleep(12)
    during = snapshot(f'{label}-during')
    log(f'giữa lúc truyền (màn hình tắt): {during} | đã gửi {up.sent >> 20} MB')
    report['during'] = during

    last, last_t = up.sent, time.time()
    while up.is_alive():
        up.join(3)
        log(f'  ... {up.sent >> 20}/{BIG_SIZE >> 20} MB | dịch vụ nền: {fgs_on()} | '
            f'tiến trình: {sh(f"pidof {PKG}").strip() or "KHÔNG CÒN"}')
        if up.sent != last:
            last, last_t = up.sent, time.time()
        elif time.time() - last_t > STALL_TIMEOUT + 15:
            log('  ... không còn tiến triển')
            break
    report['upload'] = up.result or f'đứng ở {up.sent >> 20} MB'
    report['sent_mb'] = up.sent >> 20
    log(f'kết quả gửi: {report["upload"]}')
    if report['upload'] != 'HTTP 200' and t_off:
        text = adb('logcat', '-d', '-v', 'time', '-T', t_off, timeout=60)
        noise = ('queryConfigs', 'MediaProvider', 'JavaBinder', 'gle.android.gms', 'Finsky', 'GoogleInputMethod',
                 'freezing', 'unfroze', 'AppOps', 'ActivityManagerService', 'Binder.java', 'Throwable')
        lines = [ln for ln in text.splitlines() if not any(k in ln for k in noise)]
        log(f'--- toàn bộ logcat từ lúc tắt màn hình ({len(lines)} dòng, in tối đa 120 dòng đầu) ---')
        for ln in lines[:120]:
            print('   ' + ln[:260])
        print('--- hết ---', flush=True)

    time.sleep(4)
    size = sh(f'stat -c %s /storage/emulated/0/Download/GuiNhanh/{big_name}').strip()
    report['file_size_ok'] = size == str(BIG_SIZE)
    log(f'kích thước tệp trên máy: {size} (cần {BIG_SIZE})')
    pics = sh('ls /storage/emulated/0/Pictures/GuiNhanh/')
    media = sh('content query --uri content://media/external/images/media --projection _display_name:relative_path '
               f"--where \"_display_name='{jpg_name}'\"")
    report['photo_in_gallery'] = jpg_name in pics and jpg_name in media
    log(f'ảnh trong Thư viện: {report["photo_in_gallery"]} ({media.strip()[:160]})')

    restore_power()
    time.sleep(3)
    after = snapshot(f'{label}-after')
    report['after'] = after
    log(f'sau khi xong: {after}')
    print_logcat(since)
    return report


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--apk', required=True)
    ap.add_argument('--old-dir')
    args = ap.parse_args()

    log('root: ' + adb('root').strip())
    adb('wait-for-device', timeout=120)
    time.sleep(3)
    log('Android ' + sh('getprop ro.build.version.release').strip() + ', SDK ' +
        sh('getprop ro.build.version.sdk').strip())
    setup_network()

    reports = []
    log('mạng mặc định: ' + network_summary())
    try:
        reports.append(run_case('ban-moi-co-wifi', args.apk))
    except Exception as e:
        log(f'phép thử khi bật Wi-Fi lỗi khi chạy: {e}')
    restore_power()

    # Máy ảo có 2 mạng: Wi-Fi ảo (wlan0, 10.0.2.16) và mạng di động ảo (eth0, 10.0.2.15). Cổng chuyển tiếp
    # của máy ảo chỉ tới được eth0, nên tắt Wi-Fi ảo để eth0 là mạng chính - giống điện thoại thật đang
    # truyền qua mạng chính của nó (Wi-Fi nhà).
    sh('svc wifi disable')
    time.sleep(8)
    log('mạng mặc định sau khi tắt Wi-Fi ảo: ' + network_summary())

    old = sorted(glob.glob(os.path.join(args.old_dir, '*.apk'))) if args.old_dir else []
    if old:
        try:
            reports.append(run_case('ban-cu', old[0]))
        except Exception as e:
            log(f'bản cũ lỗi khi chạy thử: {e}')
        restore_power()
    new = run_case('ban-moi', args.apk)
    reports.append(new)
    restore_power()

    save_log('summary.json', json.dumps(reports, ensure_ascii=False, indent=2))
    log('TÓM TẮT:\n' + json.dumps(reports, ensure_ascii=False, indent=2))

    during = new.get('during') or {}
    after = new.get('after') or {}
    checks = {
        'nhận đủ tệp khi tắt màn hình + Doze': new.get('upload') == 'HTTP 200' and new.get('file_size_ok'),
        'có dịch vụ nền lúc truyền': during.get('foreground_service'),
        'giữ wake lock lúc truyền': during.get('wake_lock'),
        'nhả wake lock sau khi xong': not after.get('wake_lock', True),
        'tắt dịch vụ nền sau khi xong': not after.get('foreground_service', True),
        'gỡ thông báo sau khi xong': not after.get('notification', True),
    }
    for name, ok in checks.items():
        log(f'{"ĐẠT " if ok else "LỖI "} {name}')
    if 'IDLE' not in str(during.get('doze')):
        log('Chú ý: máy ảo không vào được Doze sâu, phép thử mạng chưa thật chặt.')
    sys.exit(0 if all(checks.values()) else 1)


if __name__ == '__main__':
    main()

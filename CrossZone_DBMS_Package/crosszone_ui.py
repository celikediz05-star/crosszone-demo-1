#!/usr/bin/env python3
"""
CrossZone DBMS — Live SQL Server Management & Demo Web Interface
MIS-3301 Database Management Systems | Yaşar University (Fall 2026-2027)
Team: Emir Arslan (23110002021), Ediz Çelik (23110002046), Kaan Hepsümerler (23110002022)
"""

import json
import os
import re
import threading
import webbrowser
from datetime import date, datetime, time as dtime
from decimal import Decimal
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

pymssql = None
pyodbc = None

try:
    import pyodbc as _pyodbc
    pyodbc = _pyodbc
except ImportError:
    pass

try:
    import pymssql as _pymssql
    pymssql = _pymssql
except ImportError:
    pass

IS_WINDOWS = os.name == "nt"
DEFAULT_SERVER = r".\SQLEXPRESS" if IS_WINDOWS else "localhost"
DEFAULT_TRUSTED = "1" if IS_WINDOWS else "0"

DB_CONFIG = {
    "server": os.environ.get("CROSSZONE_SERVER", DEFAULT_SERVER),
    "port": int(os.environ.get("CROSSZONE_PORT", "1433")),
    "database": os.environ.get("CROSSZONE_DB", "CrossZoneDB"),
    "user": os.environ.get("CROSSZONE_USER", "sa"),
    "password": os.environ.get("CROSSZONE_PASS", "CrossZone2026!"),
    "trusted": os.environ.get("CROSSZONE_TRUSTED", DEFAULT_TRUSTED) == "1",
}

PORT = int(os.environ.get("CROSSZONE_UI_PORT", "5050"))


def get_active_driver(cfg=None):
    cfg = cfg or DB_CONFIG
    if cfg.get("trusted"):
        return "pyodbc" if pyodbc is not None else None
    if IS_WINDOWS and pyodbc is not None:
        return "pyodbc"
    if pymssql is not None:
        return "pymssql"
    if pyodbc is not None:
        return "pyodbc"
    return None


def serialize_val(v):
    if v is None:
        return None
    if isinstance(v, Decimal):
        return float(v)
    if isinstance(v, (date, datetime)):
        return v.isoformat()
    if isinstance(v, dtime):
        return v.strftime("%H:%M:%S")
    if isinstance(v, bytes):
        return v.decode("utf-8", errors="replace")
    return v


def extract_sql_error(exc):
    msg = str(exc)
    if hasattr(exc, "args") and len(exc.args) >= 2:
        code = exc.args[0]
        raw = exc.args[1]
        if isinstance(raw, bytes):
            raw = raw.decode("utf-8", errors="replace")
        if isinstance(code, int) and isinstance(raw, str):
            clean_msg = raw.split("DB-Lib error message")[0].strip()
            return {"code": code, "message": clean_msg or raw}
        if isinstance(raw, str):
            matches = re.findall(
                r"\[SQL Server\](.+?)\s*\((\d+)\)(?:\s*\([^)]+\))?",
                raw,
            )
            if matches:
                # Prefer primary business/constraint error over generic 3621/3609 wrapper messages
                chosen = matches[0]
                for m_text, m_code in matches:
                    if int(m_code) not in (3609, 3621):
                        chosen = (m_text, m_code)
                        break
                return {"code": int(chosen[1]), "message": chosen[0].strip()}
            code_match = re.search(r"\((\d+)\)\s*(?:\([^)]+\))?\s*$", raw)
            cleaned = re.sub(r"^(?:\[[^\]]+\]\s*)+", "", raw).strip()
            return {
                "code": int(code_match.group(1)) if code_match else None,
                "message": cleaned or raw,
            }
    return {"code": None, "message": msg}


def get_connection():
    cfg = DB_CONFIG
    driver = get_active_driver(cfg)

    if driver is None:
        if cfg.get("trusted"):
            raise RuntimeError(
                "Windows Authentication için 'pyodbc' gerekir. Terminalde şu komutu çalıştırın: pip install pyodbc"
            )
        raise RuntimeError(
            "SQL Server Python sürücüsü yüklü değil. Terminalde şu komutu çalıştırın: pip install pyodbc"
        )

    if driver == "pymssql":
        return pymssql.connect(
            server=cfg["server"],
            port=cfg["port"],
            user=cfg["user"],
            password=cfg["password"],
            database=cfg["database"],
            login_timeout=5,
            timeout=15,
            autocommit=True,
            charset="UTF-8",
        )
    else:
        drivers = [d for d in pyodbc.drivers() if "SQL Server" in d]
        preferred = None
        for cand in [
            "ODBC Driver 18 for SQL Server",
            "ODBC Driver 17 for SQL Server",
            "SQL Server Native Client 11.0",
            "SQL Server",
        ]:
            if cand in drivers:
                preferred = cand
                break
        if not preferred:
            preferred = drivers[0] if drivers else "ODBC Driver 17 for SQL Server"

        srv = cfg["server"]
        if not cfg["trusted"] and "," not in srv and "\\" not in srv and cfg["port"]:
            srv = f"{srv},{cfg['port']}"

        extra = "TrustServerCertificate=yes;" if "ODBC Driver" in preferred else ""

        if cfg["trusted"]:
            conn_str = (
                f"DRIVER={{{preferred}}};SERVER={srv};DATABASE={cfg['database']};"
                f"Trusted_Connection=yes;{extra}"
            )
        else:
            conn_str = (
                f"DRIVER={{{preferred}}};SERVER={srv};DATABASE={cfg['database']};"
                f"UID={cfg['user']};PWD={cfg['password']};{extra}"
            )
        return pyodbc.connect(conn_str, timeout=5, autocommit=True)


def run_query(sql, params=None, fetch=True):
    params = tuple(params) if params is not None else ()
    driver = get_active_driver()
    exec_sql = sql.replace("%s", "?") if driver == "pyodbc" else sql

    conn = get_connection()
    try:
        cur = conn.cursor()
        cur.execute(exec_sql, params)
        if not fetch:
            rowcount = cur.rowcount
            if driver == "pyodbc":
                while cur.nextset():
                    pass
            return {"rowcount": rowcount}

        while cur.description is None:
            if not cur.nextset():
                return []

        cols = [col[0] for col in cur.description]
        rows = []
        for r in cur.fetchall():
            rows.append({cols[i]: serialize_val(r[i]) for i in range(len(cols))})
        return rows
    finally:
        try:
            conn.close()
        except Exception:
            pass

HTML_PAGE = '<!DOCTYPE html>\n<html lang="tr">\n<head>\n<meta charset="UTF-8" />\n<meta name="viewport" content="width=device-width, initial-scale=1.0" />\n<title>CrossZone DBMS — Live SQL Server Management Console</title>\n<style>\n  :root {\n    --navy: #1B365D;\n    --navy-dark: #122642;\n    --teal: #0E7490;\n    --teal-light: #ECFEFF;\n    --cyan: #67E8F9;\n    --bg: #F1F5F9;\n    --card: #FFFFFF;\n    --text: #1E293B;\n    --muted: #64748B;\n    --border: #CBD5E1;\n    --green: #047857;\n    --green-bg: #ECFDF5;\n    --amber: #B45309;\n    --amber-bg: #FFFBEB;\n    --red: #B91C1C;\n    --red-bg: #FEF2F2;\n  }\n  * { box-sizing: border-box; margin: 0; padding: 0; }\n  body {\n    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;\n    background: var(--bg);\n    color: var(--text);\n    line-height: 1.45;\n  }\n  header {\n    background: linear-gradient(135deg, var(--navy-dark), var(--navy));\n    color: #fff;\n    padding: 16px 28px;\n    border-bottom: 4px solid var(--teal);\n    display: flex;\n    justify-content: space-between;\n    align-items: center;\n    flex-wrap: wrap;\n    gap: 12px;\n  }\n  .brand h1 { font-size: 20px; font-weight: 700; letter-spacing: 0.3px; }\n  .brand p { font-size: 12px; color: var(--cyan); margin-top: 2px; }\n  .header-right { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }\n  .status-pill {\n    font-size: 12px; font-weight: 600; padding: 6px 12px; border-radius: 999px;\n    display: inline-flex; align-items: center; gap: 6px;\n  }\n  .status-ok { background: rgba(16, 185, 129, 0.2); color: #A7F3D0; border: 1px solid #10B981; }\n  .status-err { background: rgba(239, 68, 68, 0.2); color: #FECACA; border: 1px solid #EF4444; }\n  .btn {\n    border: none; border-radius: 7px; padding: 8px 14px; font-size: 13px;\n    font-weight: 600; cursor: pointer; transition: 0.15s;\n  }\n  .btn-primary { background: var(--teal); color: #fff; }\n  .btn-primary:hover { background: #0B5E75; }\n  .btn-navy { background: var(--navy); color: #fff; }\n  .btn-navy:hover { background: var(--navy-dark); }\n  .btn-outline { background: transparent; color: #fff; border: 1px solid rgba(255,255,255,0.45); }\n  .btn-outline:hover { background: rgba(255,255,255,0.12); }\n  .btn-sm { padding: 4px 9px; font-size: 11.5px; border-radius: 5px; }\n  .btn-danger { background: var(--red); color: #fff; }\n  .btn-danger:hover { background: #991B1B; }\n  .btn-success { background: var(--green); color: #fff; }\n  .btn-success:hover { background: #065F46; }\n\n  nav.tabs {\n    background: #fff; border-bottom: 1px solid var(--border);\n    padding: 0 28px; display: flex; gap: 4px; overflow-x: auto;\n  }\n  nav.tabs button {\n    background: none; border: none; border-bottom: 3px solid transparent;\n    padding: 13px 16px; font-size: 13.5px; font-weight: 600; color: var(--muted);\n    cursor: pointer; white-space: nowrap;\n  }\n  nav.tabs button.active { color: var(--navy); border-bottom-color: var(--teal); }\n  nav.tabs button:hover { color: var(--navy); }\n\n  main { max-width: 1320px; margin: 20px auto; padding: 0 20px 40px; }\n  .tab-panel { display: none; }\n  .tab-panel.active { display: block; }\n\n  .kpi-grid {\n    display: grid; grid-template-columns: repeat(auto-fit, minmax(210px, 1fr));\n    gap: 14px; margin-bottom: 18px;\n  }\n  .kpi-card {\n    background: #fff; border: 1px solid var(--border); border-radius: 10px;\n    padding: 15px 18px; border-left: 4px solid var(--navy);\n  }\n  .kpi-card.teal { border-left-color: var(--teal); }\n  .kpi-card.green { border-left-color: var(--green); }\n  .kpi-card.amber { border-left-color: var(--amber); }\n  .kpi-card.red { border-left-color: var(--red); }\n  .kpi-label { font-size: 11.5px; text-transform: uppercase; color: var(--muted); font-weight: 700; letter-spacing: 0.4px; }\n  .kpi-val { font-size: 26px; font-weight: 800; color: var(--navy); margin-top: 4px; }\n  .kpi-sub { font-size: 11.5px; color: var(--muted); margin-top: 2px; }\n\n  .card {\n    background: #fff; border: 1px solid var(--border); border-radius: 10px;\n    margin-bottom: 18px; overflow: hidden;\n  }\n  .card-hdr {\n    background: var(--navy); color: #fff; padding: 11px 16px;\n    display: flex; justify-content: space-between; align-items: center; gap: 10px; flex-wrap: wrap;\n  }\n  .card-hdr.teal { background: var(--teal); }\n  .card-hdr h2 { font-size: 14.5px; font-weight: 700; }\n  .card-body { padding: 16px; }\n\n  .grid-2 { display: grid; grid-template-columns: repeat(auto-fit, minmax(380px, 1fr)); gap: 18px; }\n  .form-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(180px, 1fr)); gap: 12px; }\n  .field label { display: block; font-size: 12px; font-weight: 700; color: var(--navy); margin-bottom: 4px; }\n  .field input, .field select {\n    width: 100%; padding: 8px 10px; border: 1px solid var(--border); border-radius: 6px;\n    font-size: 13px; background: #fff; color: var(--text);\n  }\n  .field input:focus, .field select:focus { outline: 2px solid var(--teal); border-color: var(--teal); }\n\n  .table-wrap { overflow-x: auto; }\n  table { width: 100%; border-collapse: collapse; font-size: 12.8px; }\n  th {\n    background: #F8FAFC; color: var(--navy); text-align: left;\n    padding: 9px 10px; border-bottom: 2px solid var(--border); font-weight: 700; white-space: nowrap;\n  }\n  td { padding: 8px 10px; border-bottom: 1px solid #E2E8F0; vertical-align: middle; }\n  tr:hover td { background: #F8FAFC; }\n\n  .badge {\n    display: inline-block; padding: 3px 8px; border-radius: 999px;\n    font-size: 11px; font-weight: 700; white-space: nowrap;\n  }\n  .b-active { background: var(--green-bg); color: var(--green); border: 1px solid #A7F3D0; }\n  .b-warn { background: var(--amber-bg); color: var(--amber); border: 1px solid #FDE68A; }\n  .b-expired { background: var(--red-bg); color: var(--red); border: 1px solid #FECACA; }\n  .b-info { background: var(--teal-light); color: var(--teal); border: 1px solid #A5F3FC; }\n  .b-muted { background: #F1F5F9; color: #475569; border: 1px solid #CBD5E1; }\n\n  .alert {\n    padding: 12px 14px; border-radius: 8px; font-size: 13px; margin-bottom: 14px;\n    display: none; white-space: pre-wrap;\n  }\n  .alert.show { display: block; }\n  .alert-ok { background: var(--green-bg); border: 1px solid #6EE7B7; color: #065F46; }\n  .alert-err { background: var(--red-bg); border: 1px solid #FCA5A5; color: #991B1B; }\n  .alert-info { background: var(--teal-light); border: 1px solid #67E8F9; color: #155E75; }\n\n  .preset-bar {\n    display: flex; flex-wrap: wrap; gap: 8px; margin-bottom: 14px;\n    padding: 10px 12px; background: #F8FAFC; border: 1px dashed var(--border); border-radius: 8px;\n    align-items: center;\n  }\n  .preset-bar span { font-size: 12px; font-weight: 700; color: var(--navy); margin-right: 4px; }\n\n  .sql-preview {\n    background: #0F172A; color: #E2E8F0; font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;\n    font-size: 12px; padding: 10px 12px; border-radius: 7px; margin-top: 12px; overflow-x: auto;\n  }\n  .bar-bg { background: #E2E8F0; border-radius: 999px; height: 9px; width: 120px; display: inline-block; overflow: hidden; vertical-align: middle; margin-right: 6px; }\n  .bar-fill { background: var(--teal); height: 100%; border-radius: 999px; }\n\n  .modal-backdrop {\n    position: fixed; inset: 0; background: rgba(15, 23, 42, 0.55);\n    display: none; align-items: center; justify-content: center; z-index: 999; padding: 16px;\n  }\n  .modal-backdrop.open { display: flex; }\n  .modal { background: #fff; border-radius: 12px; max-width: 520px; width: 100%; overflow: hidden; box-shadow: 0 20px 50px rgba(0,0,0,0.25); }\n  .modal-body { padding: 18px; }\n  .modal-actions { display: flex; justify-content: flex-end; gap: 8px; margin-top: 16px; }\n</style>\n</head>\n<body>\n\n<header>\n  <div class="brand">\n    <h1>CrossZone DBMS — Studio Management Console</h1>\n    <p>MIS-3301 Live SQL Server 2022 Interface &nbsp;•&nbsp; Yaşar University (Emir Arslan, Ediz Çelik, Kaan Hepsümerler)</p>\n  </div>\n  <div class="header-right">\n    <span id="connStatus" class="status-pill status-err">⏳ Bağlantı kontrol ediliyor...</span>\n    <button class="btn btn-outline" onclick="openConnModal()">⚙️ Bağlantı Ayarları</button>\n    <button class="btn btn-primary" onclick="refreshAll()">🔄 Yenile</button>\n  </div>\n</header>\n\n<nav class="tabs">\n  <button class="active" onclick="switchTab(\'overview\', this)">📊 Genel Bakış &amp; Üyelikler</button>\n  <button onclick="switchTab(\'booking\', this)">📅 Randevu &amp; Trigger/SP Demo</button>\n  <button onclick="switchTab(\'crud\', this)">➕ Üye &amp; Abonelik Ekle</button>\n  <button onclick="switchTab(\'analytics\', this)">💰 Gelir &amp; Eğitmen İş Yükü</button>\n  <button onclick="switchTab(\'explorer\', this)">🗄️ Ham Tablolar &amp; FK Testi</button>\n</nav>\n\n<main>\n  <div id="globalError" class="alert alert-err"></div>\n\n  <!-- TAB 1 -->\n  <section id="tab-overview" class="tab-panel active">\n    <div class="kpi-grid">\n      <div class="kpi-card"><div class="kpi-label">Toplam Üye</div><div class="kpi-val" id="kpiMembers">—</div><div class="kpi-sub">tbl_MEMBERS</div></div>\n      <div class="kpi-card green"><div class="kpi-label">Aktif Abonelik</div><div class="kpi-val" id="kpiActive">—</div><div class="kpi-sub">Canlı GETDATE() Kontrolü</div></div>\n      <div class="kpi-card red"><div class="kpi-label">Süresi Dolmuş / Yenileme</div><div class="kpi-val" id="kpiExpired">—</div><div class="kpi-sub">vw_ActiveMemberSubscriptions</div></div>\n      <div class="kpi-card teal"><div class="kpi-label">Toplam Gelir (TRY)</div><div class="kpi-val" id="kpiRevenue">—</div><div class="kpi-sub">Tarihsel PaidAmount Toplamı</div></div>\n      <div class="kpi-card amber"><div class="kpi-label">Aktif Eğitmen</div><div class="kpi-val" id="kpiTrainers">—</div><div class="kpi-sub">EmploymentStatus = 1</div></div>\n    </div>\n\n    <div class="card">\n      <div class="card-hdr">\n        <h2>vw_ActiveMemberSubscriptions — Dinamik Üyelik Durumu &amp; Yenileme Alarmları</h2>\n        <div style="display:flex; gap:8px; align-items:center;">\n          <span id="memberCountBadge" style="font-size:12px; color:var(--cyan); font-weight:700;"></span>\n          <input id="memberSearch" type="text" placeholder="Üye ara..." oninput="renderMembersView()" style="padding:5px 9px; border-radius:5px; border:none; font-size:12.5px;" />\n          <label style="font-size:12px; display:flex; align-items:center; gap:5px; cursor:pointer;">\n            <input type="checkbox" id="onlyLatestChk" checked onchange="loadOverview()" /> Sadece Güncel Sözleşme (IsLatestContract = 1)\n          </label>\n        </div>\n      </div>\n      <div class="card-body">\n        <div class="table-wrap">\n          <table>\n            <thead>\n              <tr>\n                <th>ID</th><th>Üye Adı</th><th>Telefon</th><th>Plan</th><th>Başlangıç</th><th>Bitiş</th><th>Ödenen (TRY)</th><th>Durum</th><th>Kalan Gün</th><th>Yenileme Uyarısı</th>\n              </tr>\n            </thead>\n            <tbody id="tblActiveSubs"></tbody>\n          </table>\n        </div>\n        <div class="sql-preview">SQL View: SELECT * FROM dbo.vw_ActiveMemberSubscriptions WHERE IsLatestContract = 1 ORDER BY MemberID;</div>\n      </div>\n    </div>\n  </section>\n\n  <!-- TAB 2 -->\n  <section id="tab-booking" class="tab-panel">\n    <div class="card">\n      <div class="card-hdr teal">\n        <h2>Yeni PT Seansı Oluştur (dbo.sp_BookTrainingSession + trg_PreventBookingOverlap)</h2>\n      </div>\n      <div class="card-body">\n        <div class="preset-bar">\n          <span>⚡ Canlı Demo Hazır Senaryolar:</span>\n          <button class="btn btn-sm btn-success" onclick="applyPreset(\'valid\')">🟢 Arka Arkaya Geçerli (12:00)</button>\n          <button class="btn btn-sm btn-danger" onclick="applyPreset(\'partial\')">🔴 Trigger Kısmi Çakışma (50001)</button>\n          <button class="btn btn-sm btn-danger" onclick="applyPreset(\'exact\')">🔴 Exact-Slot Index (2601)</button>\n          <button class="btn btn-sm btn-danger" onclick="applyPreset(\'expired\')">🔴 Süresi Dolmuş Üye (50013)</button>\n          <button class="btn btn-sm btn-danger" onclick="applyPreset(\'former\')">🔴 Eski Eğitmen (50012)</button>\n        </div>\n\n        <div id="bookingAlert" class="alert"></div>\n\n        <form id="bookingForm" onsubmit="submitBooking(event)">\n          <div class="form-grid">\n            <div class="field"><label>Üye (tbl_MEMBERS)</label><select id="bkMember" required></select></div>\n            <div class="field"><label>Eğitmen (tbl_TRAINERS)</label><select id="bkTrainer" required></select></div>\n            <div class="field"><label>Tarih (BookingDate)</label><input type="date" id="bkDate" value="2026-12-14" required /></div>\n            <div class="field"><label>Başlangıç Saati (StartTime)</label><input type="time" id="bkTime" value="12:00" step="60" required /></div>\n            <div class="field"><label>Süre (CHECK: 30/45/60/90)</label>\n              <select id="bkDuration">\n                <option value="30">30 dk</option>\n                <option value="45">45 dk</option>\n                <option value="60" selected>60 dk</option>\n                <option value="90">90 dk</option>\n              </select>\n            </div>\n          </div>\n          <div style="margin-top:14px; display:flex; gap:10px; align-items:center;">\n            <button type="submit" class="btn btn-navy">🚀 Randevuyu Kaydet (EXEC sp_BookTrainingSession)</button>\n            <span style="font-size:12px; color:var(--muted);">Çakışma, pasif eğitmen veya süresi dolmuş üyelik varsa SQL Server hatası doğrudan burada görünür.</span>\n          </div>\n        </form>\n      </div>\n    </div>\n\n    <div class="card">\n      <div class="card-hdr">\n        <h2>vw_DailySessionSchedule — Resepsiyon Günlük Seans Programı</h2>\n        <span style="font-size:12px; color:var(--cyan);">İptal edilen saatler UX_Trainer_ActiveSlot sayesinde tekrar rezerve edilebilir</span>\n      </div>\n      <div class="card-body">\n        <div class="table-wrap">\n          <table>\n            <thead>\n              <tr>\n                <th>ID</th><th>Tarih</th><th>Saat Aralığı</th><th>Süre</th><th>Eğitmen</th><th>Branş</th><th>Üye</th><th>Durum</th><th>Abonelik</th><th>İşlem</th>\n              </tr>\n            </thead>\n            <tbody id="tblSchedule"></tbody>\n          </table>\n        </div>\n      </div>\n    </div>\n  </section>\n\n  <!-- TAB 3 -->\n  <section id="tab-crud" class="tab-panel">\n    <div class="grid-2">\n      <div class="card">\n        <div class="card-hdr"><h2>Yeni Üye Kaydı (INSERT INTO dbo.tbl_MEMBERS)</h2></div>\n        <div class="card-body">\n          <div id="memberAlert" class="alert"></div>\n          <form onsubmit="submitMember(event)">\n            <div class="form-grid">\n              <div class="field"><label>Ad (FirstName)</label><input id="mFirst" required placeholder="Örn: Deniz" /></div>\n              <div class="field"><label>Soyad (LastName)</label><input id="mLast" required placeholder="Örn: Kılıç" /></div>\n              <div class="field"><label>Telefon (UNIQUE)</label><input id="mPhone" required placeholder="+905351234567" /></div>\n              <div class="field"><label>E-posta (Opsiyonel / Filtered UNIQUE)</label><input id="mEmail" placeholder="deniz@mail.com (boş bırakılabilir)" /></div>\n            </div>\n            <div style="margin-top:14px;"><button type="submit" class="btn btn-navy">💾 Üyeyi Kaydet</button></div>\n          </form>\n          <div class="sql-preview">Kısıtlar: UQ_Members_PhoneNumber, UX_Members_Email_NotNull (WHERE Email IS NOT NULL), CK_Members_Email</div>\n        </div>\n      </div>\n\n      <div class="card">\n        <div class="card-hdr teal"><h2>Yeni Abonelik Tanımla (INSERT INTO dbo.tbl_SUBSCRIPTIONS)</h2></div>\n        <div class="card-body">\n          <div id="subAlert" class="alert"></div>\n          <form onsubmit="submitSubscription(event)">\n            <div class="form-grid">\n              <div class="field"><label>Üye</label><select id="subMember" required></select></div>\n              <div class="field"><label>Üyelik Paketi</label><select id="subPlan" onchange="onPlanChange()" required></select></div>\n              <div class="field"><label>Başlangıç Tarihi</label><input type="date" id="subStart" onchange="onPlanChange()" required /></div>\n              <div class="field"><label>Bitiş Tarihi (EndDate &gt; StartDate)</label><input type="date" id="subEnd" required /></div>\n              <div class="field"><label>Ödenen Tutar (PaidAmount TRY)</label><input type="number" step="0.01" id="subPaid" required /></div>\n            </div>\n            <div style="margin-top:14px;"><button type="submit" class="btn btn-primary">💳 Aboneliği Kaydet</button></div>\n          </form>\n          <div class="sql-preview">Kısıtlar: FK_Subscriptions_PlanID (NO ACTION), FK_Subscriptions_MemberID (NO ACTION), CK_Subscriptions_DateRange</div>\n        </div>\n      </div>\n    </div>\n  </section>\n\n  <!-- TAB 4 -->\n  <section id="tab-analytics" class="tab-panel">\n    <div class="grid-2">\n      <div class="card">\n        <div class="card-hdr"><h2>vw_MonthlyPlanRevenue — Aylık Plan Geliri &amp; İndirim Farkı</h2></div>\n        <div class="card-body">\n          <div class="table-wrap">\n            <table>\n              <thead>\n                <tr><th>Ay</th><th>Plan</th><th>Adet</th><th>Toplam Gelir (TRY)</th><th>Katalog Farkı</th><th>Grafik</th></tr>\n              </thead>\n              <tbody id="tblRevenue"></tbody>\n            </table>\n          </div>\n        </div>\n      </div>\n\n      <div class="card">\n        <div class="card-hdr teal"><h2>vw_TrainerWeeklyWorkload — Haftalık Eğitmen İş Yükü &amp; Ödeme</h2></div>\n        <div class="card-body">\n          <div class="table-wrap">\n            <table>\n              <thead>\n                <tr><th>Hafta</th><th>Eğitmen</th><th>Branş</th><th>Tamam.</th><th>Planlı</th><th>İptal</th><th>Aktif Saat</th><th>Ödeme (TRY)</th></tr>\n              </thead>\n              <tbody id="tblWorkload"></tbody>\n            </table>\n          </div>\n        </div>\n      </div>\n    </div>\n  </section>\n\n  <!-- TAB 5 -->\n  <section id="tab-explorer" class="tab-panel">\n    <div class="card">\n      <div class="card-hdr">\n        <h2>Ham 3NF Tabloları İncele &amp; Referential Integrity Testi</h2>\n        <div style="display:flex; gap:8px; align-items:center;">\n          <span id="rawCountBadge" style="font-size:12px; color:var(--cyan); font-weight:700;"></span>\n          <select id="rawTableSelect" onchange="loadRawTable()" style="padding:6px 10px; border-radius:6px; border:none; font-size:12.5px; font-weight:600;">\n            <option value="tbl_MEMBERSHIP_PLANS">tbl_MEMBERSHIP_PLANS</option>\n            <option value="tbl_MEMBERS">tbl_MEMBERS</option>\n            <option value="tbl_TRAINERS">tbl_TRAINERS</option>\n            <option value="tbl_SUBSCRIPTIONS">tbl_SUBSCRIPTIONS</option>\n            <option value="tbl_SESSION_BOOKINGS">tbl_SESSION_BOOKINGS</option>\n          </select>\n          <button class="btn btn-sm btn-danger" onclick="testNoActionDelete()">🛡️ FK NO ACTION Testi (Trainer 5 Silme Denemesi)</button>\n        </div>\n      </div>\n      <div class="card-body">\n        <div id="explorerAlert" class="alert"></div>\n        <div class="table-wrap">\n          <table id="rawTable"><thead id="rawHead"></thead><tbody id="rawBody"></tbody></table>\n        </div>\n      </div>\n    </div>\n  </section>\n</main>\n\n<!-- CONNECTION SETTINGS MODAL -->\n<div id="connModal" class="modal-backdrop">\n  <div class="modal">\n    <div class="card-hdr">\n      <h2>⚙️ SQL Server Bağlantı Ayarları</h2>\n      <button class="btn btn-sm btn-outline" onclick="closeConnModal()">✕</button>\n    </div>\n    <div class="modal-body">\n      <div style="display:flex; gap:8px; margin-bottom:14px;">\n        <button class="btn btn-sm btn-navy" onclick="setConnPreset(\'mac\')">🍎 Mac Docker (localhost:1433)</button>\n        <button class="btn btn-sm btn-primary" onclick="setConnPreset(\'win\')">🪟 Windows (.\\SQLEXPRESS)</button>\n      </div>\n      <div class="form-grid">\n        <div class="field"><label>Server</label><input id="cfgServer" /></div>\n        <div class="field"><label>Port</label><input id="cfgPort" type="number" /></div>\n        <div class="field"><label>Database</label><input id="cfgDb" /></div>\n        <div class="field"><label>Auth Tipi</label>\n          <select id="cfgTrusted" onchange="toggleAuthFields()">\n            <option value="0">SQL Login (sa)</option>\n            <option value="1">Windows Auth (pyodbc)</option>\n          </select>\n        </div>\n        <div class="field" id="fUser"><label>Kullanıcı Adı</label><input id="cfgUser" /></div>\n        <div class="field" id="fPass"><label>Şifre</label><input id="cfgPass" type="password" /></div>\n      </div>\n      <div id="connTestMsg" class="alert" style="margin-top:12px;"></div>\n      <div class="modal-actions">\n        <button class="btn btn-outline" style="color:var(--navy); border-color:var(--border);" onclick="closeConnModal()">Kapat</button>\n        <button class="btn btn-primary" onclick="saveConnConfig()">Kaydet &amp; Bağlan</button>\n      </div>\n    </div>\n  </div>\n</div>\n\n<script>\nlet cachedActiveSubs = [];\nlet cachedPlans = [];\n\nasync function api(path, method = \'GET\', body = null) {\n  const opts = { method, headers: { \'Content-Type\': \'application/json\' } };\n  if (body !== null) opts.body = JSON.stringify(body);\n  const res = await fetch(path, opts);\n  const data = await res.json();\n  if (!res.ok || data.ok === false) {\n    const err = new Error(data.error || \'Bilinmeyen hata\');\n    err.code = data.code || null;\n    throw err;\n  }\n  return data;\n}\n\nfunction showAlert(id, type, text) {\n  const el = document.getElementById(id);\n  el.className = \'alert show \' + (type === \'ok\' ? \'alert-ok\' : type === \'info\' ? \'alert-info\' : \'alert-err\');\n  el.textContent = text;\n}\nfunction hideAlert(id) { document.getElementById(id).className = \'alert\'; }\n\nfunction switchTab(name, btn) {\n  document.querySelectorAll(\'.tab-panel\').forEach(p => p.classList.remove(\'active\'));\n  document.querySelectorAll(\'nav.tabs button\').forEach(b => b.classList.remove(\'active\'));\n  document.getElementById(\'tab-\' + name).classList.add(\'active\');\n  btn.classList.add(\'active\');\n  if (name === \'explorer\') loadRawTable();\n}\n\nfunction statusBadge(st) {\n  if (st === \'Active\' || st === \'Completed\' || st === \'Valid\') return \'<span class="badge b-active">\' + st + \'</span>\';\n  if (st === \'Upcoming\' || st === \'Scheduled\') return \'<span class="badge b-info">\' + st + \'</span>\';\n  if (st === \'Expired\' || st === \'Cancelled\' || st === \'Expired/None\') return \'<span class="badge b-expired">\' + st + \'</span>\';\n  return \'<span class="badge b-muted">\' + (st || \'—\') + \'</span>\';\n}\nfunction alertBadge(al) {\n  if (!al) return \'—\';\n  if (al.includes(\'Expiring\')) return \'<span class="badge b-warn">\' + al + \'</span>\';\n  if (al.includes(\'Renewal Required\') || al.includes(\'Needs Initial\')) return \'<span class="badge b-expired">\' + al + \'</span>\';\n  if (al.includes(\'Valid\')) return \'<span class="badge b-active">\' + al + \'</span>\';\n  return \'<span class="badge b-muted">\' + al + \'</span>\';\n}\n\nfunction fmtMoney(v) {\n  if (v === null || v === undefined) return \'—\';\n  return Number(v).toLocaleString(\'tr-TR\', { minimumFractionDigits: 2, maximumFractionDigits: 2 });\n}\n\nasync function checkHealth() {\n  const pill = document.getElementById(\'connStatus\');\n  try {\n    const res = await api(\'/api/health\');\n    pill.className = \'status-pill status-ok\';\n    pill.textContent = \'🟢 Bağlı: \' + res.database + \' (\' + res.server + \') [\' + res.driver + \']\';\n    hideAlert(\'globalError\');\n    return true;\n  } catch (e) {\n    pill.className = \'status-pill status-err\';\n    pill.textContent = \'🔴 SQL Server Bağlantısı Yok\';\n    showAlert(\'globalError\', \'err\',\n      \'SQL Server bağlantısı kurulamadı: \' + e.message +\n      \'\\n\\nKontrol edin:\\n1. SQL Server servisi (Windows: .\\\\SQLEXPRESS veya Docker) çalışıyor mu?\\n2. CrossZone_DBMS_Stage3_Implementation-v2.sql çalıştırılıp CrossZoneDB oluşturuldu mu?\\n3. Sağ üstteki "Bağlantı Ayarları"ndan sunucu ve kimlik doğrulama bilgilerini doğrulayın.\'\n    );\n    return false;\n  }\n}\n\nasync function loadOverview() {\n  const latestOnly = document.getElementById(\'onlyLatestChk\').checked ? 1 : 0;\n  const data = await api(\'/api/overview?latest=\' + latestOnly);\n  document.getElementById(\'kpiMembers\').textContent = data.kpis.total_members;\n  document.getElementById(\'kpiActive\').textContent = data.kpis.active_subs;\n  document.getElementById(\'kpiExpired\').textContent = data.kpis.expired_or_none;\n  document.getElementById(\'kpiRevenue\').textContent = fmtMoney(data.kpis.total_revenue) + \' ₺\';\n  document.getElementById(\'kpiTrainers\').textContent = data.kpis.active_trainers;\n  cachedActiveSubs = data.subscriptions;\n  renderMembersView();\n}\n\nfunction renderMembersView() {\n  const q = (document.getElementById(\'memberSearch\').value || \'\').toLowerCase();\n  const tbody = document.getElementById(\'tblActiveSubs\');\n  const rows = cachedActiveSubs.filter(r =>\n    !q || (r.MemberFullName || \'\').toLowerCase().includes(q) || (r.SubscriptionStatus || \'\').toLowerCase().includes(q) || (r.RenewalAlert || \'\').toLowerCase().includes(q)\n  );\n  const badge = document.getElementById(\'memberCountBadge\');\n  if (badge) badge.textContent = rows.length + \' / \' + cachedActiveSubs.length + \' kayıt\';\n  tbody.innerHTML = rows.map(r => `\n    <tr>\n      <td><strong>${r.MemberID}</strong></td>\n      <td><strong>${r.MemberFullName}</strong></td>\n      <td>${r.PhoneNumber || \'—\'}</td>\n      <td>${r.PlanName || \'<em>Yok</em>\'}</td>\n      <td>${r.StartDate || \'—\'}</td>\n      <td>${r.EndDate || \'—\'}</td>\n      <td>${r.PaidAmount !== null ? fmtMoney(r.PaidAmount) : \'—\'}</td>\n      <td>${statusBadge(r.SubscriptionStatus)}</td>\n      <td>${r.DaysRemaining !== null ? r.DaysRemaining : \'—\'}</td>\n      <td>${alertBadge(r.RenewalAlert)}</td>\n    </tr>\n  `).join(\'\');\n}\n\nasync function loadDropdowns() {\n  const data = await api(\'/api/lookups\');\n  cachedPlans = data.plans;\n\n  const memOpts = data.members.map(m => `<option value="${m.MemberID}">#${m.MemberID} — ${m.FirstName} ${m.LastName}</option>`).join(\'\');\n  document.getElementById(\'bkMember\').innerHTML = memOpts;\n  document.getElementById(\'subMember\').innerHTML = memOpts;\n\n  const trOpts = data.trainers.map(t =>\n    `<option value="${t.TrainerID}">#${t.TrainerID} — ${t.FirstName} ${t.LastName} (${t.Specialty})${t.EmploymentStatus ? \'\' : \' [ESKİ/PASİF]\'}</option>`\n  ).join(\'\');\n  document.getElementById(\'bkTrainer\').innerHTML = trOpts;\n\n  const plOpts = data.plans.map(p =>\n    `<option value="${p.PlanID}">#${p.PlanID} — ${p.PlanName} (${p.DurationMonths} Ay / ${fmtMoney(p.FeeAmount)} ₺)${p.IsActive ? \'\' : \' [ARŞİV]\'}</option>`\n  ).join(\'\');\n  document.getElementById(\'subPlan\').innerHTML = plOpts;\n\n  const today = new Date().toISOString().slice(0, 10);\n  if (!document.getElementById(\'subStart\').value) document.getElementById(\'subStart\').value = today;\n  onPlanChange();\n}\n\nfunction onPlanChange() {\n  const pid = Number(document.getElementById(\'subPlan\').value);\n  const plan = cachedPlans.find(p => p.PlanID === pid);\n  if (!plan) return;\n  document.getElementById(\'subPaid\').value = plan.FeeAmount;\n  const startVal = document.getElementById(\'subStart\').value;\n  if (startVal) {\n    const dt = new Date(startVal + \'T00:00:00\');\n    dt.setMonth(dt.getMonth() + Number(plan.DurationMonths));\n    document.getElementById(\'subEnd\').value = dt.toISOString().slice(0, 10);\n  }\n}\n\nasync function loadSchedule() {\n  const data = await api(\'/api/schedule\');\n  const tbody = document.getElementById(\'tblSchedule\');\n  tbody.innerHTML = data.rows.map(r => `\n    <tr>\n      <td><strong>${r.BookingID}</strong></td>\n      <td>${r.BookingDate}</td>\n      <td>${(r.StartTime || \'\').slice(0,5)} – ${(r.EndTime || \'\').slice(0,5)}</td>\n      <td>${r.DurationMinutes} dk</td>\n      <td>${r.TrainerFullName}</td>\n      <td>${r.Specialty}</td>\n      <td>${r.MemberFullName}</td>\n      <td>${statusBadge(r.BookingStatus)}</td>\n      <td>${statusBadge(r.SubscriptionStatusOnDate)}</td>\n      <td style="white-space:nowrap;">\n        ${r.BookingStatus === \'Scheduled\'\n          ? `<button class="btn btn-sm btn-success" onclick="updateBookingStatus(${r.BookingID},\'Completed\')">Tamamla</button>\n             <button class="btn btn-sm btn-danger" onclick="updateBookingStatus(${r.BookingID},\'Cancelled\')">İptal Et</button>`\n          : \'<span style="color:#94A3B8; font-size:11.5px;">—</span>\'}\n      </td>\n    </tr>\n  `).join(\'\');\n}\n\nfunction applyPreset(kind) {\n  hideAlert(\'bookingAlert\');\n  if (kind === \'valid\') {\n    document.getElementById(\'bkMember\').value = \'7\';\n    document.getElementById(\'bkTrainer\').value = \'1\';\n    document.getElementById(\'bkDate\').value = \'2026-12-14\';\n    document.getElementById(\'bkTime\').value = \'12:00\';\n    document.getElementById(\'bkDuration\').value = \'60\';\n    showAlert(\'bookingAlert\', \'info\', \'Hazır Senaryo: İrem Yıldız (#7) + Can Aydın (#1) | 14 Aralık 12:00 (11:00-12:00 hemen arkası — Trigger izin verir). "Randevuyu Kaydet" butonuna basın.\');\n  } else if (kind === \'partial\') {\n    document.getElementById(\'bkMember\').value = \'7\';\n    document.getElementById(\'bkTrainer\').value = \'1\';\n    document.getElementById(\'bkDate\').value = \'2026-12-14\';\n    document.getElementById(\'bkTime\').value = \'10:30\';\n    document.getElementById(\'bkDuration\').value = \'60\';\n    showAlert(\'bookingAlert\', \'info\', \'Hazır Senaryo: Can Aydın (#1) 10:00-11:00 arası dolu iken 10:30 randevusu -> trg_PreventBookingOverlap Error 50001 ile engelleyecek!\');\n  } else if (kind === \'exact\') {\n    document.getElementById(\'bkMember\').value = \'7\';\n    document.getElementById(\'bkTrainer\').value = \'1\';\n    document.getElementById(\'bkDate\').value = \'2026-12-14\';\n    document.getElementById(\'bkTime\').value = \'10:00\';\n    document.getElementById(\'bkDuration\').value = \'60\';\n    showAlert(\'bookingAlert\', \'info\', \'Hazır Senaryo: Can Aydın (#1) 14 Aralık 10:00 birebir aynı saat -> UX_Trainer_ActiveSlot Filtered Unique Index Error 2601 ile engelleyecek!\');\n  } else if (kind === \'expired\') {\n    document.getElementById(\'bkMember\').value = \'2\';\n    document.getElementById(\'bkTrainer\').value = \'1\';\n    document.getElementById(\'bkDate\').value = \'2026-12-18\';\n    document.getElementById(\'bkTime\').value = \'14:00\';\n    document.getElementById(\'bkDuration\').value = \'60\';\n    showAlert(\'bookingAlert\', \'info\', \'Hazır Senaryo: Mert Kaya (#2 — Süresi Dolmuş) -> sp_BookTrainingSession Error 50013 ile engelleyecek!\');\n  } else if (kind === \'former\') {\n    document.getElementById(\'bkMember\').value = \'1\';\n    document.getElementById(\'bkTrainer\').value = \'5\';\n    document.getElementById(\'bkDate\').value = \'2026-12-18\';\n    document.getElementById(\'bkTime\').value = \'14:00\';\n    document.getElementById(\'bkDuration\').value = \'60\';\n    showAlert(\'bookingAlert\', \'info\', \'Hazır Senaryo: Onur Taş (#5 — EmploymentStatus=0) -> sp_BookTrainingSession Error 50012 ile engelleyecek!\');\n  }\n}\n\nasync function submitBooking(e) {\n  e.preventDefault();\n  const rawTime = document.getElementById(\'bkTime\').value;\n  const payload = {\n    member_id: Number(document.getElementById(\'bkMember\').value),\n    trainer_id: Number(document.getElementById(\'bkTrainer\').value),\n    booking_date: document.getElementById(\'bkDate\').value,\n    start_time: rawTime.length === 5 ? rawTime + \':00\' : rawTime,\n    duration_minutes: Number(document.getElementById(\'bkDuration\').value),\n  };\n  try {\n    const res = await api(\'/api/bookings\', \'POST\', payload);\n    showAlert(\'bookingAlert\', \'ok\', "✅ Randevu SQL Server\'a başarıyla kaydedildi! Yeni BookingID = " + res.booking_id);\n    await loadSchedule();\n    await loadAnalytics();\n  } catch (err) {\n    const codeTxt = err.code ? (\'SQL Error \' + err.code + \' — \') : \'\';\n    showAlert(\'bookingAlert\', \'err\', \'🛑 SQL Server Tarafından Engellendi!\\n\' + codeTxt + err.message);\n  }\n}\n\nasync function updateBookingStatus(id, status) {\n  try {\n    await api(\'/api/bookings/status\', \'POST\', { booking_id: id, status });\n    showAlert(\'bookingAlert\', \'ok\', "✅ BookingID #" + id + " durumu \'" + status + "\' olarak güncellendi.");\n    await loadSchedule();\n    await loadAnalytics();\n  } catch (err) {\n    showAlert(\'bookingAlert\', \'err\', \'Hata: \' + err.message);\n  }\n}\n\nasync function submitMember(e) {\n  e.preventDefault();\n  try {\n    const res = await api(\'/api/members\', \'POST\', {\n      first_name: document.getElementById(\'mFirst\').value.trim(),\n      last_name: document.getElementById(\'mLast\').value.trim(),\n      phone: document.getElementById(\'mPhone\').value.trim(),\n      email: document.getElementById(\'mEmail\').value.trim() || null,\n    });\n    showAlert(\'memberAlert\', \'ok\', \'✅ Yeni üye kaydedildi! MemberID = \' + res.member_id);\n    e.target.reset();\n    await refreshAll();\n  } catch (err) {\n    showAlert(\'memberAlert\', \'err\', \'🛑 SQL Server Hatası \' + (err.code || \'\') + \': \' + err.message);\n  }\n}\n\nasync function submitSubscription(e) {\n  e.preventDefault();\n  try {\n    const res = await api(\'/api/subscriptions\', \'POST\', {\n      member_id: Number(document.getElementById(\'subMember\').value),\n      plan_id: Number(document.getElementById(\'subPlan\').value),\n      start_date: document.getElementById(\'subStart\').value,\n      end_date: document.getElementById(\'subEnd\').value,\n      paid_amount: Number(document.getElementById(\'subPaid\').value),\n    });\n    showAlert(\'subAlert\', \'ok\', \'✅ Yeni abonelik kaydedildi! SubscriptionID = \' + res.subscription_id);\n    await refreshAll();\n  } catch (err) {\n    showAlert(\'subAlert\', \'err\', \'🛑 SQL Server Hatası \' + (err.code || \'\') + \': \' + err.message);\n  }\n}\n\nasync function loadAnalytics() {\n  const data = await api(\'/api/analytics\');\n  const maxRev = Math.max(1, ...data.revenue.map(r => Number(r.TotalRevenueTRY || 0)));\n  document.getElementById(\'tblRevenue\').innerHTML = data.revenue.map(r => {\n    const pct = Math.round((Number(r.TotalRevenueTRY || 0) / maxRev) * 100);\n    const v = Number(r.CatalogVarianceTRY || 0);\n    const vTxt = v < 0 ? `<span style="color:var(--red); font-weight:700;">${fmtMoney(v)} ₺</span>` : \'0,00 ₺\';\n    return `\n      <tr>\n        <td><strong>${r.YearMonth}</strong></td>\n        <td>${r.PlanName}</td>\n        <td>${r.SubscriptionsSold}</td>\n        <td><strong>${fmtMoney(r.TotalRevenueTRY)} ₺</strong></td>\n        <td>${vTxt}</td>\n        <td><span class="bar-bg"><span class="bar-fill" style="width:${pct}%"></span></span></td>\n      </tr>\n    `;\n  }).join(\'\');\n\n  document.getElementById(\'tblWorkload\').innerHTML = data.workload.map(w => `\n    <tr>\n      <td><strong>${w.WeekStartDate}</strong></td>\n      <td>${w.TrainerFullName}</td>\n      <td>${w.Specialty}</td>\n      <td>${w.CompletedSessions}</td>\n      <td>${w.ScheduledSessions}</td>\n      <td>${w.CancelledSessions}</td>\n      <td><strong>${Number(w.ActiveWorkloadHours).toFixed(2)} sa</strong></td>\n      <td><strong>${fmtMoney(w.CompletedPayoutTRY)} ₺</strong></td>\n    </tr>\n  `).join(\'\');\n}\n\nasync function loadRawTable() {\n  const tbl = document.getElementById(\'rawTableSelect\').value;\n  hideAlert(\'explorerAlert\');\n  try {\n    const data = await api(\'/api/table?name=\' + encodeURIComponent(tbl));\n    const rBadge = document.getElementById(\'rawCountBadge\');\n    if (rBadge) rBadge.textContent = data.rows.length + \' kayıt\';\n    if (!data.rows.length) {\n      document.getElementById(\'rawHead\').innerHTML = \'\';\n      document.getElementById(\'rawBody\').innerHTML = \'<tr><td>Kayıt yok</td></tr>\';\n      return;\n    }\n    const cols = Object.keys(data.rows[0]);\n    document.getElementById(\'rawHead\').innerHTML = \'<tr>\' + cols.map(c => \'<th>\' + c + \'</th>\').join(\'\') + \'</tr>\';\n    document.getElementById(\'rawBody\').innerHTML = data.rows.map(r =>\n      \'<tr>\' + cols.map(c => \'<td>\' + (r[c] === null ? \'<em style="color:#94A3B8">NULL</em>\' : r[c]) + \'</td>\').join(\'\') + \'</tr>\'\n    ).join(\'\');\n  } catch (err) {\n    showAlert(\'explorerAlert\', \'err\', err.message);\n  }\n}\n\nasync function testNoActionDelete() {\n  try {\n    await api(\'/api/test-fk-delete\', \'POST\', {});\n    showAlert(\'explorerAlert\', \'err\', \'Beklenmeyen durum: Silme işlemi engellenmedi.\');\n  } catch (err) {\n    showAlert(\'explorerAlert\', \'ok\',\n      \'✅ Referential Integrity (ON DELETE NO ACTION) Doğrulandı!\\n\' +\n      \'DELETE FROM dbo.tbl_TRAINERS WHERE TrainerID = 5;\\n\' +\n      \'SQL Error \' + (err.code || 547) + \': \' + err.message\n    );\n  }\n}\n\nasync function openConnModal() {\n  const cfg = await api(\'/api/config\');\n  document.getElementById(\'cfgServer\').value = cfg.server;\n  document.getElementById(\'cfgPort\').value = cfg.port;\n  document.getElementById(\'cfgDb\').value = cfg.database;\n  document.getElementById(\'cfgTrusted\').value = cfg.trusted ? \'1\' : \'0\';\n  document.getElementById(\'cfgUser\').value = cfg.user;\n  document.getElementById(\'cfgPass\').value = \'\';\n  toggleAuthFields();\n  hideAlert(\'connTestMsg\');\n  document.getElementById(\'connModal\').classList.add(\'open\');\n}\nfunction closeConnModal() { document.getElementById(\'connModal\').classList.remove(\'open\'); }\nfunction toggleAuthFields() {\n  const tr = document.getElementById(\'cfgTrusted\').value === \'1\';\n  document.getElementById(\'fUser\').style.display = tr ? \'none\' : \'block\';\n  document.getElementById(\'fPass\').style.display = tr ? \'none\' : \'block\';\n}\nfunction setConnPreset(os) {\n  if (os === \'mac\') {\n    document.getElementById(\'cfgServer\').value = \'localhost\';\n    document.getElementById(\'cfgPort\').value = \'1433\';\n    document.getElementById(\'cfgDb\').value = \'CrossZoneDB\';\n    document.getElementById(\'cfgTrusted\').value = \'0\';\n    document.getElementById(\'cfgUser\').value = \'sa\';\n    document.getElementById(\'cfgPass\').value = \'CrossZone2026!\';\n  } else {\n    document.getElementById(\'cfgServer\').value = \'.\\\\SQLEXPRESS\';\n    document.getElementById(\'cfgPort\').value = \'1433\';\n    document.getElementById(\'cfgDb\').value = \'CrossZoneDB\';\n    document.getElementById(\'cfgTrusted\').value = \'1\';\n  }\n  toggleAuthFields();\n}\nasync function saveConnConfig() {\n  try {\n    await api(\'/api/config\', \'POST\', {\n      server: document.getElementById(\'cfgServer\').value.trim(),\n      port: Number(document.getElementById(\'cfgPort\').value || 1433),\n      database: document.getElementById(\'cfgDb\').value.trim(),\n      trusted: document.getElementById(\'cfgTrusted\').value === \'1\',\n      user: document.getElementById(\'cfgUser\').value.trim(),\n      password: document.getElementById(\'cfgPass\').value,\n    });\n    const ok = await checkHealth();\n    if (ok) {\n      showAlert(\'connTestMsg\', \'ok\', \'✅ Bağlantı başarılı!\');\n      await refreshAll();\n      setTimeout(closeConnModal, 600);\n    } else {\n      showAlert(\'connTestMsg\', \'err\', \'❌ Bağlanılamadı. Bilgileri kontrol edin.\');\n    }\n  } catch (err) {\n    showAlert(\'connTestMsg\', \'err\', err.message);\n  }\n}\n\nasync function refreshAll() {\n  const ok = await checkHealth();\n  if (!ok) return;\n  await Promise.all([loadOverview(), loadDropdowns(), loadSchedule(), loadAnalytics()]);\n}\n\nwindow.addEventListener(\'DOMContentLoaded\', refreshAll);\n</script>\n</body>\n</html>\n'

ALLOWED_TABLES = {
    "tbl_MEMBERSHIP_PLANS",
    "tbl_MEMBERS",
    "tbl_TRAINERS",
    "tbl_SUBSCRIPTIONS",
    "tbl_SESSION_BOOKINGS",
}


class CrossZoneHandler(BaseHTTPRequestHandler):
    def log_message(self, format, *args):
        pass

    def _send_json(self, obj, status=200):
        raw = json.dumps(obj, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def _read_json(self):
        length = int(self.headers.get("Content-Length", "0"))
        if length <= 0:
            return {}
        return json.loads(self.rfile.read(length).decode("utf-8"))

    def do_GET(self):
        parsed = urlparse(self.path)
        path = parsed.path
        qs = parse_qs(parsed.query)

        if path == "/" or path == "/index.html":
            raw = HTML_PAGE.encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)
            return

        if path == "/api/config":
            self._send_json({
                "ok": True,
                "server": DB_CONFIG["server"],
                "port": DB_CONFIG["port"],
                "database": DB_CONFIG["database"],
                "user": DB_CONFIG["user"],
                "trusted": DB_CONFIG["trusted"],
                "driver": get_active_driver(),
            })
            return

        try:
            if path == "/api/health":
                run_query("SELECT 1 AS Ping;")
                self._send_json({
                    "ok": True,
                    "server": DB_CONFIG["server"],
                    "database": DB_CONFIG["database"],
                    "driver": get_active_driver(),
                })
            elif path == "/api/overview":
                latest = qs.get("latest", ["1"])[0] == "1"
                where_sql = "WHERE IsLatestContract = 1" if latest else ""
                subs = run_query(
                    f"""
                    SELECT MemberID, MemberFullName, PhoneNumber, Email, SubscriptionID,
                           PlanName, StartDate, EndDate, PaidAmount, SubscriptionStatus,
                           DaysRemaining, RenewalAlert, IsLatestContract
                    FROM dbo.vw_ActiveMemberSubscriptions
                    {where_sql}
                    ORDER BY MemberID, EndDate DESC;
                    """
                )
                kpi_rows = run_query(
                    """
                    SELECT
                        (SELECT COUNT(*) FROM dbo.tbl_MEMBERS) AS total_members,
                        (SELECT COUNT(*) FROM dbo.vw_ActiveMemberSubscriptions WHERE IsLatestContract = 1 AND SubscriptionStatus = N'Active') AS active_subs,
                        (SELECT COUNT(*) FROM dbo.vw_ActiveMemberSubscriptions WHERE IsLatestContract = 1 AND SubscriptionStatus IN (N'Expired', N'No Subscription')) AS expired_or_none,
                        (SELECT ISNULL(SUM(PaidAmount), 0) FROM dbo.tbl_SUBSCRIPTIONS) AS total_revenue,
                        (SELECT COUNT(*) FROM dbo.tbl_TRAINERS WHERE EmploymentStatus = 1) AS active_trainers;
                    """
                )
                self._send_json({"ok": True, "kpis": kpi_rows[0], "subscriptions": subs})
            elif path == "/api/lookups":
                members = run_query("SELECT MemberID, FirstName, LastName FROM dbo.tbl_MEMBERS ORDER BY MemberID;")
                trainers = run_query("SELECT TrainerID, FirstName, LastName, Specialty, EmploymentStatus FROM dbo.tbl_TRAINERS ORDER BY TrainerID;")
                plans = run_query("SELECT PlanID, PlanName, DurationMonths, FeeAmount, IsActive FROM dbo.tbl_MEMBERSHIP_PLANS ORDER BY PlanID;")
                self._send_json({"ok": True, "members": members, "trainers": trainers, "plans": plans})
            elif path == "/api/schedule":
                rows = run_query(
                    """
                    SELECT BookingID, BookingDate, StartTime, EndTime, DurationMinutes,
                           BookingStatus, TrainerID, TrainerFullName, Specialty,
                           MemberID, MemberFullName, MemberPhone, SubscriptionStatusOnDate
                    FROM dbo.vw_DailySessionSchedule
                    ORDER BY BookingDate DESC, StartTime ASC, BookingID DESC;
                    """
                )
                self._send_json({"ok": True, "rows": rows})
            elif path == "/api/analytics":
                revenue = run_query(
                    """
                    SELECT RevenueYear, RevenueMonth, YearMonth, PlanID, PlanName,
                           CurrentCatalogFee, SubscriptionsSold, TotalRevenueTRY,
                           AvgPaidAmountTRY, CatalogVarianceTRY
                    FROM dbo.vw_MonthlyPlanRevenue
                    ORDER BY RevenueYear, RevenueMonth, PlanID;
                    """
                )
                workload = run_query(
                    """
                    SELECT TrainerID, TrainerFullName, Specialty, WeekStartDate, WeekEndDate,
                           TotalBookings, CompletedSessions, ScheduledSessions, CancelledSessions,
                           ActiveWorkloadHours, CompletedPayoutTRY
                    FROM dbo.vw_TrainerWeeklyWorkload
                    ORDER BY WeekStartDate DESC, TrainerID;
                    """
                )
                self._send_json({"ok": True, "revenue": revenue, "workload": workload})
            elif path == "/api/table":
                tname = qs.get("name", ["tbl_MEMBERS"])[0]
                if tname not in ALLOWED_TABLES:
                    self._send_json({"ok": False, "error": "Geçersiz tablo adı."}, 400)
                    return
                rows = run_query(f"SELECT TOP (1000) * FROM dbo.{tname};")
                self._send_json({"ok": True, "rows": rows})
            else:
                self._send_json({"ok": False, "error": "Not found"}, 404)
        except Exception as exc:
            err = extract_sql_error(exc)
            self._send_json({"ok": False, "code": err["code"], "error": err["message"]}, 400)

    def do_POST(self):
        path = urlparse(self.path).path
        try:
            data = self._read_json()

            if path == "/api/config":
                DB_CONFIG["server"] = data.get("server", DB_CONFIG["server"])
                DB_CONFIG["port"] = int(data.get("port", DB_CONFIG["port"]))
                DB_CONFIG["database"] = data.get("database", DB_CONFIG["database"])
                DB_CONFIG["trusted"] = bool(data.get("trusted", False))
                DB_CONFIG["user"] = data.get("user", DB_CONFIG["user"])
                if data.get("password"):
                    DB_CONFIG["password"] = data["password"]
                self._send_json({"ok": True})
                return

            if path == "/api/bookings":
                rows = run_query(
                    """
                    SET NOCOUNT ON;
                    DECLARE @NewID INT;
                    EXEC dbo.sp_BookTrainingSession
                        @MemberID = %s,
                        @TrainerID = %s,
                        @BookingDate = %s,
                        @StartTime = %s,
                        @DurationMinutes = %s,
                        @NewBookingID = @NewID OUTPUT;
                    SELECT @NewID AS BookingID;
                    """,
                    (
                        int(data["member_id"]),
                        int(data["trainer_id"]),
                        data["booking_date"],
                        data["start_time"],
                        int(data["duration_minutes"]),
                    ),
                )
                bid = rows[0]["BookingID"] if rows else None
                self._send_json({"ok": True, "booking_id": bid})

            elif path == "/api/bookings/status":
                status = data.get("status")
                if status not in ("Scheduled", "Completed", "Cancelled"):
                    self._send_json({"ok": False, "error": "Geçersiz BookingStatus"}, 400)
                    return
                run_query(
                    "UPDATE dbo.tbl_SESSION_BOOKINGS SET BookingStatus = %s WHERE BookingID = %s;",
                    (status, int(data["booking_id"])),
                    fetch=False,
                )
                self._send_json({"ok": True})

            elif path == "/api/members":
                rows = run_query(
                    """
                    SET NOCOUNT ON;
                    INSERT INTO dbo.tbl_MEMBERS (FirstName, LastName, PhoneNumber, Email)
                    VALUES (%s, %s, %s, %s);
                    SELECT CAST(SCOPE_IDENTITY() AS INT) AS MemberID;
                    """,
                    (data["first_name"], data["last_name"], data["phone"], data.get("email")),
                )
                self._send_json({"ok": True, "member_id": rows[0]["MemberID"] if rows else None})

            elif path == "/api/subscriptions":
                rows = run_query(
                    """
                    SET NOCOUNT ON;
                    INSERT INTO dbo.tbl_SUBSCRIPTIONS (PlanID, MemberID, StartDate, EndDate, PaidAmount)
                    VALUES (%s, %s, %s, %s, %s);
                    SELECT CAST(SCOPE_IDENTITY() AS INT) AS SubscriptionID;
                    """,
                    (
                        int(data["plan_id"]),
                        int(data["member_id"]),
                        data["start_date"],
                        data["end_date"],
                        float(data["paid_amount"]),
                    ),
                )
                self._send_json({"ok": True, "subscription_id": rows[0]["SubscriptionID"] if rows else None})

            elif path == "/api/test-fk-delete":
                run_query("DELETE FROM dbo.tbl_TRAINERS WHERE TrainerID = 5;", fetch=False)
                self._send_json({"ok": True})

            else:
                self._send_json({"ok": False, "error": "Not found"}, 404)
        except Exception as exc:
            err = extract_sql_error(exc)
            self._send_json({"ok": False, "code": err["code"], "error": err["message"]}, 400)


def detect_windows_server():
    if not IS_WINDOWS or pyodbc is None or os.environ.get("CROSSZONE_SERVER"):
        return
    drivers = [d for d in pyodbc.drivers() if "SQL Server" in d]
    preferred = None
    for cand in [
        "ODBC Driver 18 for SQL Server",
        "ODBC Driver 17 for SQL Server",
        "SQL Server Native Client 11.0",
        "SQL Server",
    ]:
        if cand in drivers:
            preferred = cand
            break
    if not preferred:
        return
    extra = "TrustServerCertificate=yes;" if "ODBC Driver" in preferred else ""
    candidates = [
        DB_CONFIG["server"],
        r".\SQLEXPRESS",
        "localhost",
        r".\SQLEXPRESS01",
        r"(localdb)\MSSQLLocalDB",
    ]
    seen = set()
    for srv in candidates:
        if not srv or srv in seen:
            continue
        seen.add(srv)
        try:
            conn_str = (
                f"DRIVER={{{preferred}}};SERVER={srv};DATABASE={DB_CONFIG['database']};"
                f"Trusted_Connection=yes;{extra}"
            )
            c = pyodbc.connect(conn_str, timeout=2, autocommit=True)
            c.close()
            DB_CONFIG["server"] = srv
            DB_CONFIG["trusted"] = True
            return
        except Exception:
            continue


def main():
    detect_windows_server()
    url = f"http://127.0.0.1:{PORT}"
    active_driver = get_active_driver()
    target_str = (
        f"{DB_CONFIG['server']} (Windows Auth) / {DB_CONFIG['database']}"
        if DB_CONFIG["trusted"]
        else f"{DB_CONFIG['server']}:{DB_CONFIG['port']} / {DB_CONFIG['database']}"
    )
    print("=" * 68)
    print("  CrossZone DBMS — Live SQL Server Management Console")
    print(f"  Driver : {active_driver or 'YÜKLÜ DEĞİL (pip install pyodbc)'}")
    print(f"  Target : {target_str}")
    print(f"  URL    : {url}")
    print("  Durdurmak için Ctrl+C tuşlarına basın.")
    print("=" * 68)

    httpd = ThreadingHTTPServer(("127.0.0.1", PORT), CrossZoneHandler)
    if os.environ.get("CROSSZONE_NO_BROWSER", "0") != "1":
        threading.Timer(0.8, lambda: webbrowser.open(url)).start()
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        print("\nSunucu kapatılıyor...")
        httpd.server_close()


if __name__ == "__main__":
    main()

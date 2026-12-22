#!/usr/bin/env python3
"""
CrossZone DBMS — Otomatik Veritabani Kurulum Betigi (Windows / SQL Server)
CrossZone_DBMS_Stage3_Implementation-v2.sql dosyasini UTF-8 olarak SQL Server'a yukler.
"""

import argparse
import os
import re
import sys

try:
    import pyodbc
except ImportError:
    print("[HATA] 'pyodbc' yuklu degil. Once su komutu calistirin: pip install pyodbc")
    sys.exit(1)


def pick_odbc_driver():
    drivers = [d for d in pyodbc.drivers() if "SQL Server" in d]
    for cand in [
        "ODBC Driver 18 for SQL Server",
        "ODBC Driver 17 for SQL Server",
        "SQL Server Native Client 11.0",
        "SQL Server",
    ]:
        if cand in drivers:
            return cand
    if drivers:
        return drivers[0]
    print("[HATA] Sistemde SQL Server ODBC surucusu bulunamadi.")
    print("Lutfen Microsoft ODBC Driver 17 veya 18 for SQL Server kurun.")
    sys.exit(1)


def build_conn_str(driver, server, database="master", user=None, password=None):
    extra = "TrustServerCertificate=yes;" if "ODBC Driver" in driver else ""
    if user:
        return f"DRIVER={{{driver}}};SERVER={server};DATABASE={database};UID={user};PWD={password or ''};{extra}"
    return f"DRIVER={{{driver}}};SERVER={server};DATABASE={database};Trusted_Connection=yes;{extra}"


def detect_server(driver, user=None, password=None):
    candidates = [
        r".\SQLEXPRESS",
        "localhost",
        r".\SQLEXPRESS01",
        r"(localdb)\MSSQLLocalDB",
    ]
    for srv in candidates:
        try:
            c = pyodbc.connect(build_conn_str(driver, srv, "master", user, password), timeout=3, autocommit=True)
            c.close()
            return srv
        except Exception:
            continue
    return None


def split_go_batches(sql_text):
    batches = []
    current = []
    for line in sql_text.splitlines():
        if re.match(r"^\s*GO\s*(?:--.*)?$", line, flags=re.IGNORECASE):
            chunk = "\n".join(current).strip()
            if chunk:
                batches.append(chunk)
            current = []
        else:
            current.append(line)
    tail = "\n".join(current).strip()
    if tail:
        batches.append(tail)
    return batches


def main():
    parser = argparse.ArgumentParser(description="CrossZoneDB otomatik kurulum araci")
    parser.add_argument("--server", default=None, help="SQL Server ornek adi (orn: .\\SQLEXPRESS veya localhost)")
    parser.add_argument("--user", default=None, help="SQL Login kullanici adi (bos birakilirsa Windows Auth)")
    parser.add_argument("--password", default=None, help="SQL Login sifresi")
    parser.add_argument(
        "--sql",
        default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "CrossZone_DBMS_Stage3_Implementation-v2.sql"),
        help="Calistirilacak SQL betigi yolu",
    )
    args = parser.parse_args()

    if not os.path.isfile(args.sql):
        print(f"[HATA] SQL dosyasi bulunamadi: {args.sql}")
        sys.exit(1)

    driver = pick_odbc_driver()
    server = args.server or detect_server(driver, args.user, args.password)
    if not server:
        print("[HATA] Calisan bir yerel SQL Server ornegi bulunamadi.")
        print("SQL Server Express / Developer kurulu ve servisinin calistigindan emin olun.")
        print("Farkli bir sunucu adi icin: python setup_db.py --server SUNUCU_ADI")
        sys.exit(1)

    print("=" * 64)
    print("  CrossZone DBMS — Veritabani Kurulumu")
    print(f"  Surucu : {driver}")
    print(f"  Sunucu : {server}")
    print(f"  Betik  : {os.path.basename(args.sql)}")
    print("=" * 64)

    with open(args.sql, "r", encoding="utf-8-sig") as f:
        sql_text = f.read()

    batches = split_go_batches(sql_text)
    conn = pyodbc.connect(build_conn_str(driver, server, "master", args.user, args.password), timeout=10, autocommit=True)
    try:
        cur = conn.cursor()
        for idx, batch in enumerate(batches, start=1):
            cur.execute(batch)
            while cur.nextset():
                pass
        print(f"[OK] {len(batches)} SQL blogu hatasiz calistirildi.")

        # Verify loaded counts
        cur.execute("USE CrossZoneDB;")
        tables = [
            "tbl_MEMBERSHIP_PLANS",
            "tbl_TRAINERS",
            "tbl_MEMBERS",
            "tbl_SUBSCRIPTIONS",
            "tbl_SESSION_BOOKINGS",
        ]
        print("\nYuklenen Kayit Sayilari:")
        for t in tables:
            cur.execute(f"SELECT COUNT(*) FROM dbo.{t};")
            cnt = cur.fetchone()[0]
            print(f"  - {t:<24s}: {cnt}")
    finally:
        conn.close()

    print("\n[BASARILI] CrossZoneDB kuruluma ve demoya hazir!")


if __name__ == "__main__":
    main()

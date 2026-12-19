"""SQLite UAT fixture backend. Never mount with real customer or partner data.

Production must implement MarketplaceBackend against the existing Postgres
registries, durable inbox, inventory authority, and checkout/order services.
"""
import hashlib
import hmac
import json
import os
import secrets
import sqlite3
import time
from collections import Counter
from contextlib import closing, contextmanager
from datetime import datetime, timezone
from pathlib import Path

from .uniware import Seller

def dump(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False)

def digest(s):
    return hashlib.sha256(s.encode()).hexdigest()

def password_hash(password, salt):
    return hashlib.pbkdf2_hmac("sha256", password.encode(), bytes.fromhex(salt), 600000).hex()

class LocalReferenceStore:
    def __init__(self, path):
        self.path = str(path)
        if self.path == ":memory:":
            raise ValueError("Use an isolated local fixture DB file")
        Path(self.path).parent.mkdir(parents=True, exist_ok=True)
        fd = os.open(self.path, os.O_CREAT | os.O_RDWR, 0o600)
        os.close(fd)
        os.chmod(self.path, 0o600)
        with self.db() as c:
            c.executescript("""
            CREATE TABLE IF NOT EXISTS sellers(
              connection TEXT PRIMARY KEY, partner TEXT NOT NULL, username TEXT UNIQUE NOT NULL,
              salt TEXT NOT NULL, password_hash TEXT NOT NULL, shipping INTEGER NOT NULL,
              active INTEGER NOT NULL DEFAULT 1, generation INTEGER NOT NULL DEFAULT 1);
            CREATE TABLE IF NOT EXISTS tokens(
              digest TEXT PRIMARY KEY, connection TEXT NOT NULL, generation INTEGER NOT NULL,
              expires REAL NOT NULL);
            CREATE TABLE IF NOT EXISTS products(
              connection TEXT NOT NULL, product_id TEXT NOT NULL, payload TEXT NOT NULL,
              PRIMARY KEY(connection,product_id));
            CREATE TABLE IF NOT EXISTS mappings(
              connection TEXT NOT NULL, product_id TEXT NOT NULL, variant_id TEXT NOT NULL,
              facility TEXT NOT NULL, PRIMARY KEY(connection,product_id,variant_id,facility));
            CREATE TABLE IF NOT EXISTS orders(
              connection TEXT NOT NULL, order_id TEXT NOT NULL, created REAL NOT NULL,
              released INTEGER NOT NULL, payload TEXT NOT NULL,
              PRIMARY KEY(connection,order_id));
            CREATE TABLE IF NOT EXISTS inbox(
              id INTEGER PRIMARY KEY AUTOINCREMENT, connection TEXT NOT NULL, partner TEXT NOT NULL,
              kind TEXT NOT NULL, payload TEXT NOT NULL, payload_hash TEXT NOT NULL,
              received REAL NOT NULL, state TEXT NOT NULL DEFAULT 'RECONCILE_REQUIRED');
            CREATE TABLE IF NOT EXISTS artifacts(
              connection TEXT NOT NULL, item_key TEXT NOT NULL,
              courier TEXT NOT NULL, pdf BLOB NOT NULL, PRIMARY KEY(connection,item_key));
            """)

    @contextmanager
    def db(self):
        with closing(sqlite3.connect(self.path, timeout=5)) as c:
            c.row_factory = sqlite3.Row
            with c:
                yield c

    def seed_seller(self, partner, connection, username, password, third_party=False):
        salt = secrets.token_hex(16)
        with self.db() as c:
            c.execute("INSERT INTO sellers(connection,partner,username,salt,password_hash,shipping) VALUES(?,?,?,?,?,?)",
                      (connection, partner, username, salt, password_hash(password, salt), int(third_party)))

    def disable(self, connection):
        with self.db() as c:
            c.execute("UPDATE sellers SET active=0,generation=generation+1 WHERE connection=?", (connection,))
            c.execute("DELETE FROM tokens WHERE connection=?", (connection,))

    def authenticate(self, username, password):
        with self.db() as c:
            row = c.execute("SELECT * FROM sellers WHERE username=?", (username,)).fetchone()
            calc = password_hash(password, row["salt"] if row else "00"*16)
            if row is None or not hmac.compare_digest(calc, row["password_hash"]) or not row["active"]:
                return None
            token = secrets.token_urlsafe(32)
            c.execute("DELETE FROM tokens WHERE expires<=?", (time.time(),))
            c.execute("INSERT INTO tokens VALUES(?,?,?,?)",
                      (digest(token), row["connection"], row["generation"], time.time()+86400))
            return token

    def resolve_token(self, token):
        with self.db() as c:
            row = c.execute("""SELECT s.* FROM tokens t JOIN sellers s ON t.connection=s.connection
              WHERE t.digest=? AND t.expires>? AND s.active=1 AND t.generation=s.generation""",
                            (digest(token), time.time())).fetchone()
        return Seller(row["partner"], row["connection"], bool(row["shipping"]),row["generation"]) if row else None

    @staticmethod
    def _scope(c, s):
        row = c.execute("SELECT * FROM sellers WHERE connection=? AND partner=? AND active=1",
                        (s.connection_id, s.partner_id)).fetchone()
        if row is None or bool(row["shipping"]) != s.third_party_shipping or row["generation"]!=s.generation:
            raise PermissionError("Connection no longer active")

    def seed_product(self, connection, payload, facility_codes):
        # Only already-approved, canonical channel listing projections.
        assert payload["id"] and payload["parentTitle"] and payload["brand"]
        assert payload["variants"] and all(v["live"] is True for v in payload["variants"])
        with self.db() as c:
            c.execute("INSERT INTO products VALUES(?,?,?)", (connection,payload["id"],dump(payload)))
            for v in payload["variants"]:
                for f in facility_codes:
                    c.execute("INSERT INTO mappings VALUES(?,?,?,?)", (connection,payload["id"],v["variantId"],f))

    def seed_order(self, connection, payload, *, released):
        # Released means payment approved (or explicit approved COD), stock
        # protected and only this OMS route selected. Never derive from API call.
        created = datetime.fromisoformat(payload["orderDate"])
        if created.tzinfo is None:
            raise ValueError("Use fixture timezone")
        if not payload.get("orderItems"):
            raise ValueError("Missing order lines")
        with self.db() as c:
            row = c.execute("SELECT shipping FROM sellers WHERE connection=?", (connection,)).fetchone()
            if row is None or bool(row["shipping"]) != payload["thirdPartyShipping"]:
                raise ValueError("Shipment authority mismatch")
            c.execute("INSERT INTO orders VALUES(?,?,?,?,?)",
                      (connection,payload["id"],created.timestamp(),int(released),dump(payload)))

    def products_count(self, s):
        with self.db() as c:
            self._scope(c,s)
            return sum(len(json.loads(r[0])["variants"]) for r in c.execute(
                       "SELECT payload FROM products WHERE connection=?", (s.connection_id,)))

    def products(self, s, page, skus):
        with self.db() as c:
            self._scope(c,s)
            ps = [json.loads(r[0]) for r in c.execute(
                  "SELECT payload FROM products WHERE connection=? ORDER BY product_id", (s.connection_id,))]
        if skus:
            for p in ps:
                p["variants"] = [v for v in p["variants"] if v["sku"] in skus]
            ps = [p for p in ps if p["variants"]]
        return ps[(page-1)*50:page*50]

    def orders(self, s, page, size, start, end, order_id):
        with self.db() as c:
            self._scope(c,s)
            if order_id is not None:
                rows = c.execute("SELECT payload FROM orders WHERE connection=? AND released=1 AND order_id=?",
                                 (s.connection_id,order_id))
            else:
                rows = c.execute("""SELECT payload FROM orders WHERE connection=? AND released=1
                  AND created BETWEEN ? AND ? ORDER BY created,order_id""", (s.connection_id,start.timestamp(),end.timestamp()))
            data = [json.loads(r[0]) for r in rows]
        if order_id is None:
            data = [p for p in data if p["orderStatus"] == "CREATED"]
        return data[(page-1)*size:page*size]

    def _enqueue(self,c,s,kind,payload):
        record = dump(payload)
        c.execute("INSERT INTO inbox(connection,partner,kind,payload,payload_hash,received) VALUES(?,?,?,?,?,?)",
                  (s.connection_id,s.partner_id,kind,record,digest(record),time.time()))
        # Uniware provides no unique event ID or source timestamp for these callbacks.
        # Preserve each observation. Never infer a decrement or silently replay a side effect.

    def inventory(self,s,rows):
        failed = []
        with self.db() as c:
            c.execute("BEGIN IMMEDIATE")
            self._scope(c,s)
            seen = Counter((r["productId"],r["variantId"],r.get("facilityCode","")) for r in rows)
            for row in rows:
                key = (row["productId"],row["variantId"],row.get("facilityCode",""))
                found = c.execute("SELECT 1 FROM mappings WHERE connection=? AND product_id=? AND variant_id=? AND facility=?",
                                  (s.connection_id,*key)).fetchone()
                if not found or seen[key] != 1:
                    failed.append({"productId":key[0],"variantId":key[1],"message":"Missing or ambiguous SKU/facility mapping"})
                else:
                    self._enqueue(c,s,"INVENTORY_ABSOLUTE_OBSERVATION",row)
        return failed

    def _items(self,c,s):
        by_id = {}
        for r in c.execute("SELECT payload FROM orders WHERE connection=? AND released=1",(s.connection_id,)):
            order = json.loads(r[0])
            for item in order["orderItems"]:
                iid = item["orderItemId"]
                if iid in by_id:
                    raise ValueError("Ambiguous canonical item mapping")
                by_id[iid] = (order,item)
        return by_id

    def order_event(self,s,kind,payload):
        with self.db() as c:
            c.execute("BEGIN IMMEDIATE")
            self._scope(c,s)
            index = self._items(c,s)
            rows = payload["orderItems"]
            totals = Counter()
            for row in rows:
                totals[row["orderItemId"]] += row.get("quantity",1)
            ids = [r["orderItemId"] for r in rows]
            orders = {index[i][0]["id"] for i in ids if i in index}
            facilities = {index[i][1].get("facilityCode","") for i in ids if i in index}
            bad = []
            for row in rows:
                iid = row["orderItemId"]
                found = index.get(iid)
                if not found:
                    bad.append({"orderItemId":iid,"errorMessage":"Unknown or ineligible item"})
                    continue
                order,item = found
                valid = totals[iid] <= item["quantity"] and len(orders)==1 and len(facilities)==1
                if kind == "CANCEL":
                    valid &= (order["id"]==payload["orderId"] and
                              row["productId"]==item["productId"] and row["variantId"]==item["variantId"] and
                              item["status"] in {"CREATED","CANCELLED"})
                elif kind == "PACKAGE":
                    valid &= s.third_party_shipping and item["status"]=="CREATED"
                elif kind == "DISPATCH":
                    valid &= item["status"] in {"CREATED","DISPATCHED"}
                else:
                    valid = False
                if not valid:
                    bad.append({"orderItemId":iid,"errorMessage":"Order, facility, status or quantity mismatch"})
            if bad:
                # All-or-nothing for package/order event. Never process half a shipment.
                return [{"orderItemId":i,"errorMessage":"Order event rejected; resolve item mapping"} for i in ids]
            self._enqueue(c,s,kind,payload)
            return []

    def seed_artifact(self, s, ids, courier, pdf):
        with self.db() as c:
            self._scope(c,s)
            idx = self._items(c,s)
            if not s.third_party_shipping or not ids or any(i not in idx for i in ids):
                raise ValueError("Invalid label scope")
            if len({idx[i][0]["id"] for i in ids}) != 1 or len({idx[i][1].get("facilityCode") for i in ids}) != 1:
                raise ValueError("Mixed package")
            if any(idx[i][1]["status"] not in {"CREATED","DISPATCHED"} for i in ids):
                raise ValueError("Ineligible package")
            if not all(courier.get(k) for k in ("awbNo","courierCode","courierName")) or not pdf.startswith(b"%PDF-"):
                raise ValueError("Unverified artifact")
            key=dump(sorted(ids))
            current=c.execute("SELECT courier,pdf FROM artifacts WHERE connection=? AND item_key=?",(s.connection_id,key)).fetchone()
            if current:
                if current["courier"]!=dump(courier) or current["pdf"]!=pdf:
                    raise ValueError("Conflicting artifact evidence")
                return
            c.execute("INSERT INTO artifacts VALUES(?,?,?,?)", (s.connection_id,key,dump(courier),pdf))

    def _artifact(self,s,ids):
        with self.db() as c:
            self._scope(c,s)
            idx = self._items(c,s)
            if any(i not in idx or idx[i][1]["status"] not in {"CREATED","DISPATCHED"} for i in ids):
                return None
            return c.execute("SELECT * FROM artifacts WHERE connection=? AND item_key=?",
                             (s.connection_id,dump(sorted(ids)))).fetchone()

    def courier(self,s,ids):
        r = self._artifact(s,ids)
        if r:
            return {**json.loads(r["courier"]),"status":"AVAILABLE"}
        return None

    def label(self,s,ids):
        r = self._artifact(s,ids)
        return r["pdf"] if r else None

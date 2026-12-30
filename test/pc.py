"""A real Bitaqa Desk for the tests, on other ports and with an empty folder. Only the card reading is pretended.

    python pc.py <bitaqa-desk folder> <empty folder> <port>

Commands, one per line: lock, unlock, unreadable, readable, licence, save, delete, reset, extension, old
"""
import json
import os
import sys
import time

desk, data, port = sys.argv[1:]
os.environ.update(BITAQA_DATA=data, BITAQA_PORT=port)
sys.path.insert(0, desk)
sys.dont_write_bytecode = True
import socket
socket.getfqdn = lambda host="": host  # a slow look-up of names, not needed here
from pathlib import Path
from idocr import load_template
from app import reader, server  # reader now: Windows can't load its libraries while another thread waits for a command

import cv2
import numpy as np
FLAT = cv2.imencode(".jpg", np.full((108, 171, 3), 200, np.uint8))[1].tobytes()
mode = "readable"
taken = []


class Reader:
    template, licence = (load_template(server.ROOT / "templates" / f"dz_{x}_front.json") for x in ("id", "licence"))

    def front(self, img):
        if mode == "unreadable":
            raise ValueError("Can't find the card. Fill the frame, avoid glare, try again.")
        if mode == "licence":
            return {"document": "licence", "nin": "109980172000420015", "card_number": "L1", "flat": b"x"}, {}
        return {"nin": "109980172000420015", "last_name_ar": "بن علي", "flat": FLAT}, {"sex": "Not sure about this one"}

    def back(self, img):
        return {"last_name_fr": "BENALI", "first_name_fr": "YACINE", "flat": b"x", "verified": []}, {}

    def receipt(self, img):
        if mode != "readable":
            raise ValueError("This doesn't look like a deposit receipt")
        return {"last_name_ar": "بن علي", "flat": b"x", "marks": {"ratio": 1, "boxes": {}}}, {}

    def warm(self): pass
    def rest(self): pass


a = server.App(Path(data))
a.__dict__["reader"] = Reader()
a.vault.setup("long-password")
scan = a.scan
a.scan = lambda *args: (taken.append(args[1]), time.sleep(.15), scan(*args))[-1]
check = True
reply = server.Phone.reply
def answer(self, body, *args, **more):
    if isinstance(body, dict) and "check" in body and not check:
        del body["check"]
    reply(self, body, *args, **more)
server.Phone.reply = answer
server.start(a)
url = lambda host, tls=True: f"{'https' if tls else 'http'}://{host}:{server.WIFI if tls else server.USB}/p/{a.config['phone_token']}#{a.fingerprint}"
say = lambda **what: print(json.dumps(what), flush=True)
say(url=url("127.0.0.1"), usb=url("localhost", False), ips=server.lan_ips(), name=socket.gethostname())
for line in sys.stdin:
    match line.strip():
        case "lock": a.lock()
        case "unlock": a.vault.unlock("long-password")
        case ("unreadable" | "readable" | "licence") as m: mode = m
        case "save": [a.save_draft(d, {}) for d in list(a.drafts)]
        case "delete": [(a.drafts.pop(d), a.finish(d, "deleted")) for d in list(a.drafts)]
        case "reset": a.config["phone_token"] = "another"
        case "extension": a.ext_seen = time.time()
        case "old": check = False  # a Bitaqa Desk from before the phone could check
    say(drafts={d["id"]: d["sides"] for d in a.drafts.values()}, taken=taken, people=len(a.vault.people),
        saved=[{k: p.get(k) for k in ("nin", "last_name_fr", "first_name_fr", "birth_date", "birth_wilaya")} for p in a.vault.people.values()])
os._exit(0)  # the test is over

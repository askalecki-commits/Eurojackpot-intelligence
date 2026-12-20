"""Dane: zasady gry, walidacja, import/eksport CSV (format identyczny z aplikacją) i pobieranie z API lotto.pl."""
from __future__ import annotations

import csv
import datetime as dt
import io
import json
import os
import urllib.request
from dataclasses import dataclass, field
from typing import Iterable

FIRST_DRAW = dt.date(2012, 3, 23)


@dataclass(frozen=True)
class RuleSet:
    id: str
    valid_from: dt.date
    valid_to: dt.date | None
    euro_max: int
    weekdays: frozenset  # isoweekday: 2 = wtorek, 5 = piątek
    main_max: int = 50
    main_count: int = 5
    euro_count: int = 2

    def contains(self, d: dt.date) -> bool:
        return d >= self.valid_from and (self.valid_to is None or d <= self.valid_to)


ERA1 = RuleSet("EJ-2012", dt.date(2012, 3, 23), dt.date(2014, 10, 9), 8, frozenset({5}))
ERA2 = RuleSet("EJ-2014", dt.date(2014, 10, 10), dt.date(2022, 3, 24), 10, frozenset({5}))
ERA3 = RuleSet("EJ-2022", dt.date(2022, 3, 25), None, 12, frozenset({2, 5}))
RULES = [ERA1, ERA2, ERA3]


def rules_for(d: dt.date) -> RuleSet | None:
    return next((r for r in RULES if r.contains(d)), None)


@dataclass
class Draw:
    day: dt.date
    main: list[int]
    euro: list[int]
    draw_number: int | None = None
    jackpot: float | None = None
    currency: str | None = None
    source: str = "unknown"
    rule_set_id: str = field(default="")

    def __post_init__(self):
        self.main = sorted(int(x) for x in self.main)
        self.euro = sorted(int(x) for x in self.euro)
        if not self.rule_set_id:
            r = rules_for(self.day)
            self.rule_set_id = r.id if r else "UNKNOWN"


def validate(d: Draw, today: dt.date | None = None) -> list[str]:
    today = today or dt.date.today()
    errs = []
    r = rules_for(d.day)
    if d.day < FIRST_DRAW:
        errs.append("przed pierwszym losowaniem")
    if d.day > today:
        errs.append("data w przyszłości")
    if r is None:
        errs.append("brak zasad")
        return errs
    if len(d.main) != 5 or len(set(d.main)) != 5:
        errs.append("niepoprawne liczby główne")
    if len(d.euro) != 2 or len(set(d.euro)) != 2:
        errs.append("niepoprawne liczby dodatkowe")
    if any(not 1 <= x <= 50 for x in d.main):
        errs.append("liczba główna poza zakresem")
    if any(not 1 <= x <= r.euro_max for x in d.euro):
        errs.append(f"liczba dodatkowa poza zakresem 1–{r.euro_max}")
    return errs


def merge(existing: Iterable[Draw], incoming: Iterable[Draw], today: dt.date | None = None):
    """Deduplikacja po dniu; konflikt (inne liczby tego samego dnia) nie nadpisuje istniejącego rekordu."""
    by_day = {d.day: d for d in existing}
    inserted, conflicts, rejected = [], [], []
    for d in incoming:
        e = validate(d, today)
        if e:
            rejected.append((d, e))
            continue
        old = by_day.get(d.day)
        if old is None:
            by_day[d.day] = d
            inserted.append(d)
        elif (old.main, old.euro) != (d.main, d.euro):
            conflicts.append((old, d))
    return sorted(by_day.values(), key=lambda x: x.day), inserted, conflicts, rejected


CSV_HEADER = ["date", "draw_number", "m1", "m2", "m3", "m4", "m5", "e1", "e2", "jackpot", "currency", "source"]


def to_csv(draws: Iterable[Draw]) -> str:
    buf = io.StringIO()
    w = csv.writer(buf, lineterminator="\n")
    w.writerow(CSV_HEADER)
    for d in sorted(draws, key=lambda x: x.day):
        w.writerow([d.day.isoformat(), d.draw_number or "", *d.main, *d.euro,
                    "" if d.jackpot is None else f"{d.jackpot:.0f}", d.currency or "", d.source])
    return buf.getvalue()


def from_csv(text: str, default_source: str = "import CSV") -> list[Draw]:
    sample = text.splitlines()[0] if text else ""
    delim = ";" if ";" in sample and "," not in sample else ","
    out = []
    for row in csv.DictReader(io.StringIO(text), delimiter=delim):
        row = {k.strip().lower(): (v or "").strip() for k, v in row.items() if k}
        out.append(Draw(day=dt.date.fromisoformat(row["date"][:10]),
                        main=[int(row[f"m{i}"]) for i in range(1, 6)],
                        euro=[int(row["e1"]), int(row["e2"])],
                        draw_number=int(row["draw_number"]) if row.get("draw_number") else None,
                        jackpot=float(row["jackpot"]) if row.get("jackpot") else None,
                        currency=row.get("currency") or None,
                        source=row.get("source") or default_source))
    return out


# ---- Oficjalne API Totalizatora Sportowego -------------------------------------------------------
# Zweryfikowano (2026-12-10): bazowy URL https://developers.lotto.pl, nagłówek `secret` z kluczem
# wydawanym bezpłatnie przez LOTTO (kontakt: https://www.lotto.pl/kontakt), prefiks ścieżek
# /api/open/v1/lotteries/draw-results. Publiczne www.lotto.pl/api/ jest zablokowane w robots.txt
# i NIE jest używane. Szablon ścieżki można nadpisać zmienną LOTTO_HISTORY_TEMPLATE.
# Zgodnie ze specyfikacją „LOTTO OpenAPI v1.0”, tag „Wyniki” (sprawdzona 2026-12-17): pełna historia stronami
# (`by-gametype`, parametr `game`; sort = właściwość elementu w camelCase) oraz ostatnie losowanie.
DEFAULT_TEMPLATE = ("/api/open/v1/lotteries/draw-results/by-gametype?game=EuroJackpot"
                    "&index={index}&size={size}&sort=drawDate&order=DESC")
LATEST_TEMPLATE = "/api/open/v1/lotteries/draw-results/last-results-per-game?gameType=EuroJackpot"
LEGACY_TEMPLATES = ("/api/open/v1/lotteries/draw-results/by-date-per-game?gameType=EuroJackpot"
                    "&drawDate={date}&index={index}&size={size}&sort=DrawSystemId&order=DESC",
                    "/api/open/v1/lotteries/draw-results/by-date-per-game?gameType=EuroJackpot"
                    "&drawDate={date}&index=1&size=10&sort=drawDate&order=DESC")


def parse_lotto_json(payload) -> list[Draw]:
    found: dict[dt.date, Draw] = {}

    def ints(v):
        if isinstance(v, list):
            try:
                return [int(x) for x in v]
            except (TypeError, ValueError):
                return None
        if isinstance(v, str):
            parts = [p for p in v.replace(";", ",").split(",") if p.strip()]
            try:
                return [int(p) for p in parts]
            except ValueError:
                return None
        return None

    def walk(node, date=None, number=None):
        if isinstance(node, list):
            for x in node:
                walk(x, date, number)
            return
        if not isinstance(node, dict):
            return
        date = node.get("drawDate", date)
        number = node.get("drawSystemId", number)
        gt = str(node.get("gameType", "")).lower().replace("_", "").replace(" ", "")
        m, e = ints(node.get("resultsJson")), ints(node.get("specialResults"))
        if gt == "eurojackpot" and m and e and len(m) == 5 and len(e) == 2 and date:
            day = dt.date.fromisoformat(str(date)[:10])
            found.setdefault(day, Draw(day=day, main=m, euro=e, draw_number=number, source="developers.lotto.pl"))
        for v in node.values():
            if isinstance(v, (list, dict)):
                walk(v, date, number)

    walk(payload)
    return sorted(found.values(), key=lambda d: d.day)


def expected_draw_days(start: dt.date, end: dt.date) -> list[dt.date]:
    out, day = [], max(start, FIRST_DRAW)
    while day <= end:
        r = rules_for(day)
        if r and day.isoweekday() in r.weekdays:
            out.append(day)
        day += dt.timedelta(days=1)
    return out


BAYERN_ARCHIVE_URL = "https://www.lotto-bayern.de/static/gamebroker_2/de/download_files/archiv_eurojackpot.zip"
BAYERN_SOURCE = "LOTTO Bayern – archiwum Eurojackpot"


def parse_bayern_archive(text: str) -> tuple[list[Draw], list[str]]:
    """Plik TXT z oficjalnego archiwum LOTTO Bayern: wiersz „DD MM RRRR” + 5 liczb głównych + 2 liczby Euro.
    Wiersze niezgodne z zasadami gry są odrzucane (zwracane osobno)."""
    import re
    found: dict[dt.date, Draw] = {}
    rejected: list[str] = []
    for raw in text.splitlines():
        line = raw.strip()
        if not re.match(r"^\d{1,2}[\s.;,]+\d{1,2}[\s.;,]+\d{4}\b", line):
            continue
        t = [int(x) for x in re.findall(r"\d+", line)]
        try:
            d = Draw(day=dt.date(t[2], t[1], t[0]), main=sorted(t[3:8]), euro=sorted(t[8:10]), source=BAYERN_SOURCE)
        except (ValueError, IndexError):
            rejected.append(line)
            continue
        r = rules_for(d.day)
        if len(t) < 10 or validate(d) or (r and d.day.isoweekday() not in r.weekdays):
            rejected.append(line)
            continue
        found[d.day] = d
    return sorted(found.values(), key=lambda d: d.day), rejected


def fetch_bayern_archive(url: str = BAYERN_ARCHIVE_URL, opener=None) -> list[Draw]:
    """Pobiera oficjalne archiwum LOTTO Bayern (ZIP z TXT) – źródło bez klucza API."""
    import zipfile
    opener = opener or urllib.request.urlopen
    req = urllib.request.Request(url, headers={"User-Agent": "EuroJackpotIntelligence-analytics/1.2"})
    with opener(req, timeout=60) as resp:
        blob = resp.read()
    with zipfile.ZipFile(io.BytesIO(blob)) as z:
        text = "\n".join(z.read(n).decode("latin-1") for n in z.namelist() if n.lower().endswith((".txt", ".csv")))
    draws, _ = parse_bayern_archive(text)
    return draws


def fetch_lotto_history(api_key: str | None = None, base_url: str = "https://developers.lotto.pl",
                        since: dt.date | None = None, page_size: int = 100, max_pages: int = 40,
                        opener=None) -> list[Draw]:
    """Pobiera wyniki z oficjalnego API. Bez `since`: pełna historia stronami (`by-gametype`).
    Z `since` (ostatnie zapisane losowanie): najpierw `last-results-per-game`, a gdy jest luka – strony historii
    do `since`. Klucz w nagłówkach `secret` oraz `Authorization: secret: <klucz>` (oba warianty ze specyfikacji)."""
    import time
    import urllib.error
    key = api_key or os.environ.get("LOTTO_API_KEY")
    if not key:
        raise RuntimeError("Brak klucza API (LOTTO_API_KEY). Klucz wydaje bezpłatnie LOTTO: openapi@totalizator.pl")
    if not base_url.startswith("https://"):
        raise ValueError("Dozwolone są wyłącznie połączenia HTTPS")
    template = os.environ.get("LOTTO_HISTORY_TEMPLATE") or DEFAULT_TEMPLATE
    if template in LEGACY_TEMPLATES:
        template = DEFAULT_TEMPLATE
    latest = os.environ.get("LOTTO_LATEST_TEMPLATE") or LATEST_TEMPLATE
    opener = opener or urllib.request.urlopen
    headers = {"secret": key, "Authorization": f"secret: {key}", "accept": "application/json",
               "User-Agent": "EuroJackpotIntelligence-analytics/1.0"}

    def get(path):
        req = urllib.request.Request(base_url + path, headers=headers)
        for attempt in range(4):
            try:
                with opener(req, timeout=30) as resp:
                    return json.load(resp)
            except urllib.error.HTTPError as e:
                if e.code in (401, 403):
                    raise RuntimeError(f"API LOTTO odrzuciło klucz (HTTP {e.code})") from e
                if e.code == 404:
                    return None
                if (e.code == 429 or e.code >= 500) and attempt < 3:
                    time.sleep(2 ** (attempt + 1))
                    continue
                raise
        return None

    all_draws: dict[dt.date, Draw] = {}
    if since:
        last = parse_lotto_json(get(latest) or [])
        if not last or last[-1].day <= since:
            return []
        for d in last:
            all_draws[d.day] = d
        if len(expected_draw_days(since + dt.timedelta(days=1), last[-1].day)) <= 1:
            return sorted(all_draws.values(), key=lambda d: d.day)
    for index in range(1, max_pages + 1):
        payload = get(template.replace("{index}", str(index)).replace("{size}", str(page_size)))
        if payload is None:
            break
        page = parse_lotto_json(payload)
        fresh = [d for d in page if d.day not in all_draws]
        for d in page:
            all_draws[d.day] = d
        if not page or not fresh:
            break
        if since and page[0].day <= since:
            break
        if isinstance(payload, dict):
            if payload.get("showMorePossible") is False:
                break
            total = payload.get("totalRows")
            if isinstance(total, int) and index * page_size >= total:
                break
    return sorted((d for d in all_draws.values() if not since or d.day > since), key=lambda d: d.day)


def synthetic_draws(n: int, seed: int = 1, start: dt.date = FIRST_DRAW) -> list[Draw]:
    """SYNTETYCZNE losowania (uczciwy generator) – wyłącznie do testów i kalibracji metod."""
    import numpy as np
    rng = np.random.default_rng(seed)
    out, day = [], start
    while len(out) < n:
        r = rules_for(day)
        if r and day.isoweekday() in r.weekdays:
            out.append(Draw(day=day, main=list(rng.choice(np.arange(1, 51), 5, replace=False)),
                            euro=list(rng.choice(np.arange(1, r.euro_max + 1), 2, replace=False)), source="synthetic"))
        day += dt.timedelta(days=1)
    return out

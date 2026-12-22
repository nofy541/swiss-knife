#!/usr/bin/env python3
"""Generate a polished, animated star-history SVG for the Swiss Knife README.

Fetches every stargazer of ``werpon2k16/swiss-knife`` from the GitHub REST API
(``Accept: application/vnd.github.star+json``), computes cumulative growth
statistics and renders a self-contained dark neon / glassmorphism SVG chart.

Only the Python standard library is required.

Usage:
    GH_TOKEN=... python3 scripts/generate_star_history.py
    python3 scripts/generate_star_history.py --repo owner/name --output assets/star-history.svg

The SVG uses CSS/SMIL animations, has no external dependencies and degrades
gracefully for zero, one or a handful of stars.
"""

from __future__ import annotations

import argparse
import json
import math
import os
import random
import re
import sys
import time
import urllib.error
import urllib.request
from collections import Counter
from datetime import datetime, timedelta, timezone
from pathlib import Path
from xml.sax.saxutils import escape

DEFAULT_REPO = "werpon2k16/swiss-knife"
DEFAULT_OUTPUT = "assets/star-history.svg"
API_ROOT = "https://api.github.com"
PER_PAGE = 100
MAX_PAGES = 400  # hard safety cap: 40,000 stargazers
USER_AGENT = "swiss-knife-star-history/1.0"


# --------------------------------------------------------------------------
# GitHub API
# --------------------------------------------------------------------------

def _log(message: str) -> None:
    print(message, file=sys.stderr, flush=True)


def _request_json(url: str, token: str | None, attempts: int = 7) -> tuple[list, dict]:
    """GET a JSON array from the GitHub API with retries on flaky networks."""
    headers = {
        "Accept": "application/vnd.github.star+json",
        "X-GitHub-Api-Version": "2022-11-28",
        "User-Agent": USER_AGENT,
    }
    if token:
        headers["Authorization"] = f"Bearer {token}"

    delay = 2.0
    last_error: Exception | None = None

    for attempt in range(1, attempts + 1):
        try:
            request = urllib.request.Request(url, headers=headers)
            with urllib.request.urlopen(request, timeout=45) as response:
                payload = json.loads(response.read().decode("utf-8"))
                if not isinstance(payload, list):
                    raise RuntimeError(f"Unexpected GitHub API response for {url}")
                return payload, dict(response.headers)
        except urllib.error.HTTPError as exc:
            last_error = exc
            # Authentication / missing-repository errors will not fix themselves.
            if exc.code in (401, 404, 422):
                body = ""
                try:
                    body = exc.read().decode("utf-8", "replace")[:300]
                except Exception:
                    pass
                raise RuntimeError(f"GitHub API returned HTTP {exc.code} for {url}: {body}") from exc
            _log(f"  HTTP {exc.code} on attempt {attempt}/{attempts}, retrying...")
        except (urllib.error.URLError, TimeoutError, ConnectionError, OSError, json.JSONDecodeError) as exc:
            last_error = exc
            _log(f"  Network error ({exc}) on attempt {attempt}/{attempts}, retrying...")

        if attempt < attempts:
            time.sleep(delay + random.uniform(0, 1.0))
            delay = min(delay * 2, 30.0)

    raise RuntimeError(f"Failed to fetch {url} after {attempts} attempts: {last_error}")


def _next_link(headers: dict) -> str | None:
    link = headers.get("Link") or headers.get("link") or ""
    match = re.search(r'<([^>]+)>\s*;\s*rel="next"', link)
    return match.group(1) if match else None


def fetch_stargazers(repo: str, token: str | None, max_pages: int = MAX_PAGES) -> list[dict]:
    """Return raw stargazer objects (with ``starred_at``) for ``repo``."""
    url: str | None = f"{API_ROOT}/repos/{repo}/stargazers?per_page={PER_PAGE}&page=1"
    page = 1
    entries: list[dict] = []

    while url and page <= max_pages:
        _log(f"Fetching stargazers page {page}...")
        payload, headers = _request_json(url, token)
        entries.extend(item for item in payload if isinstance(item, dict))
        if len(payload) < PER_PAGE:
            break
        url = _next_link(headers)
        if not url:
            page += 1
            url = f"{API_ROOT}/repos/{repo}/stargazers?per_page={PER_PAGE}&page={page}"
        else:
            page += 1

    _log(f"Fetched {len(entries)} stargazer records.")
    return entries


def parse_starred_at(entries: list[dict]) -> list[datetime]:
    """Extract, parse and sort ``starred_at`` timestamps (UTC, ascending)."""
    stars: list[datetime] = []
    for item in entries:
        raw = item.get("starred_at")
        if not raw or not isinstance(raw, str):
            continue
        try:
            moment = datetime.fromisoformat(raw.replace("Z", "+00:00"))
        except ValueError:
            continue
        if moment.tzinfo is None:
            moment = moment.replace(tzinfo=timezone.utc)
        stars.append(moment.astimezone(timezone.utc))
    stars.sort()
    return stars


# --------------------------------------------------------------------------
# Formatting helpers
# --------------------------------------------------------------------------

def esc(value: object) -> str:
    return escape(str(value), {'"': "&quot;"})


def fmt_int(value: int) -> str:
    return f"{value:,}"


def fmt_delta(value: int) -> str:
    return f"+{value:,}"


def fmt_compact(value: int) -> str:
    if value >= 1_000_000:
        return f"{value / 1_000_000:.1f}M".replace(".0M", "M")
    if value >= 1_000:
        return f"{value / 1_000:.1f}k".replace(".0k", "k")
    return str(value)


def fmt_day(moment: datetime) -> str:
    return f"{moment.strftime('%b')} {moment.day}"


def fmt_full_day(moment: datetime) -> str:
    return f"{moment.strftime('%b')} {moment.day}, {moment.year}"


def fmt_tick(moment: datetime, with_time: bool) -> str:
    label = fmt_day(moment)
    if with_time:
        label += f" · {moment:%H:%M}"
    return label


def nice_step(axis_max: int) -> int:
    """Pick a readable integer tick step for a 0..axis_max axis."""
    if axis_max <= 4:
        return 1
    raw = axis_max / 5.0
    magnitude = 10 ** math.floor(math.log10(raw))
    normalized = raw / magnitude
    if normalized <= 1:
        step = 1
    elif normalized <= 2:
        step = 2
    elif normalized <= 5:
        step = 5
    else:
        step = 10
    return max(1, int(round(step * magnitude)))


# --------------------------------------------------------------------------
# SVG rendering
# --------------------------------------------------------------------------

SVG_WIDTH = 1000
SVG_HEIGHT = 540

STYLE = """
  .sans { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', 'Helvetica Neue', Arial, sans-serif; }
  .mono { font-family: ui-monospace, 'SF Mono', 'JetBrains Mono', Menlo, Consolas, monospace; }

  @keyframes sk-draw { from { stroke-dashoffset: 1; } to { stroke-dashoffset: 0; } }
  @keyframes sk-fade { from { opacity: 0; } to { opacity: 1; } }
  @keyframes sk-rise { from { opacity: 0; transform: translateY(14px); } to { opacity: 1; transform: translateY(0); } }
  @keyframes sk-pop { 0% { opacity: 0; transform: scale(0.2); } 70% { opacity: 1; transform: scale(1.25); } 100% { opacity: 1; transform: scale(1); } }
  @keyframes sk-breathe { 0%, 100% { opacity: 0.55; } 50% { opacity: 1; } }

  .sk-line { stroke-dasharray: 1; stroke-dashoffset: 1; animation: sk-draw 2.4s cubic-bezier(0.22, 0.8, 0.28, 1) 0.35s forwards; }
  .sk-area { opacity: 0; animation: sk-fade 1.6s ease-out 1.1s forwards; }
  .sk-rise { opacity: 0; animation: sk-rise 0.7s cubic-bezier(0.2, 0.8, 0.2, 1) both; }
  .sk-dot { opacity: 0; transform-box: fill-box; transform-origin: center; animation: sk-pop 0.5s cubic-bezier(0.2, 0.9, 0.3, 1.3) both; }
  .sk-breathe { animation: sk-breathe 3.6s ease-in-out infinite; }
  .sk-sheen { opacity: 0; animation: sk-fade 1.2s ease-out 0.1s forwards; }

  @media (prefers-reduced-motion: reduce) {
    .sk-line, .sk-area, .sk-rise, .sk-dot, .sk-breathe, .sk-sheen { animation: none; opacity: 1; stroke-dashoffset: 0; }
    .sk-area { opacity: 1; }
  }
"""


def render_svg(stars: list[datetime], now: datetime, repo: str) -> str:
    now = now.astimezone(timezone.utc)
    total = len(stars)

    # ----- statistics -----------------------------------------------------
    if total:
        first = stars[0]
        last = stars[-1]
        last_24h = sum(1 for t in stars if t >= now - timedelta(hours=24))
        last_7d = sum(1 for t in stars if t >= now - timedelta(days=7))
        last_30d = sum(1 for t in stars if t >= now - timedelta(days=30))
        day_counts = Counter(t.date() for t in stars)
        best_day, best_count = max(day_counts.items(), key=lambda kv: (kv[1], -kv[0].toordinal()))
        days_active = max(1, (now.date() - first.date()).days + 1)
        avg_per_day = total / days_active

        start = datetime(first.year, first.month, first.day, tzinfo=timezone.utc)
        end = max(now, start + timedelta(days=1), last)

        if total <= 400:
            series: list[tuple[datetime, int]] = [(t, index + 1) for index, t in enumerate(stars)]
        else:
            # Keep the path compact for very popular repositories.
            per_day = Counter(t.date() for t in stars)
            series = []
            running = 0
            for day in sorted(per_day):
                running += per_day[day]
                series.append((datetime(day.year, day.month, day.day, 23, 59, 59, tzinfo=timezone.utc), running))
    else:
        first = last = None
        last_24h = last_7d = last_30d = best_count = 0
        best_day = None
        days_active = 0
        avg_per_day = 0.0
        end = now
        start = end - timedelta(days=30)
        series = []

    span_seconds = max(1.0, (end - start).total_seconds())

    # ----- geometry -------------------------------------------------------
    margin_x = 48
    panel_x, panel_y = 36, 176
    panel_w, panel_h = SVG_WIDTH - 72, 308
    plot_l, plot_r = 72, SVG_WIDTH - 60
    plot_t, plot_b = 218, 444
    plot_w = plot_r - plot_l
    plot_h = plot_b - plot_t

    axis_max = total if total > 0 else 4
    step = nice_step(axis_max)
    y_top = max(step, int(math.ceil(axis_max / step) * step))
    y_ticks = list(range(0, y_top + 1, step))

    def sx(moment: datetime) -> float:
        return plot_l + ((moment - start).total_seconds() / span_seconds) * plot_w

    def sy(value: float) -> float:
        return plot_b - (value / y_top) * plot_h

    # ----- header text ----------------------------------------------------
    if total:
        subtitle = (
            f"since {fmt_full_day(first)}  ·  {days_active} day{'s' if days_active != 1 else ''} of growth"
        )
    else:
        subtitle = "awaiting the very first star"

    repo_label = esc(repo)
    total_label = fmt_int(total)
    total_font = 68 if len(total_label) <= 3 else (54 if len(total_label) <= 5 else 42)
    stars_word_x = 56 + len(total_label) * (total_font * 0.61) + 12

    # ----- stats tiles ----------------------------------------------------
    tiles = [
        ("LAST 24H", fmt_delta(last_24h), "rolling day"),
        ("LAST 7 DAYS", fmt_delta(last_7d), "rolling week"),
        ("LAST 30 DAYS", fmt_delta(last_30d), "rolling month"),
        ("BEST DAY", fmt_delta(best_count) if total else "—", fmt_day(best_day) if best_day else "no stars yet"),
        ("AVG / DAY", f"{avg_per_day:.1f}" if total else "0.0", "stars per day"),
    ]
    tile_y, tile_h, tile_w, tile_gap = 48, 88, 120, 10
    tiles_x0 = SVG_WIDTH - margin_x - (len(tiles) * tile_w + (len(tiles) - 1) * tile_gap)

    tile_parts: list[str] = []
    for index, (label, value, sub) in enumerate(tiles):
        x = tiles_x0 + index * (tile_w + tile_gap)
        delay = 0.08 + index * 0.07
        value_font = 26 if len(value) <= 5 else 20
        value_color = "#f8fafc" if total else "#8b93b8"
        tile_parts.append(
            f'<g class="sk-rise" style="animation-delay:{delay:.2f}s">'
            f'<rect x="{x}" y="{tile_y}" width="{tile_w}" height="{tile_h}" rx="14" fill="#ffffff" fill-opacity="0.045" stroke="#ffffff" stroke-opacity="0.09"/>'
            f'<rect x="{x}" y="{tile_y}" width="{tile_w}" height="1.5" rx="0.75" fill="url(#tileTop)" opacity="0.8"/>'
            f'<text class="sans" x="{x + 14}" y="{tile_y + 25}" font-size="9.5" font-weight="700" letter-spacing="1.3" fill="#8b93b8">{esc(label)}</text>'
            f'<text class="mono" x="{x + 14}" y="{tile_y + 56}" font-size="{value_font}" font-weight="700" fill="{value_color}">{esc(value)}</text>'
            f'<text class="sans" x="{x + 14}" y="{tile_y + 74}" font-size="9.5" fill="#7c86ad">{esc(sub)}</text>'
            f'</g>'
        )

    # ----- chart: grid, axes, ticks --------------------------------------
    grid_parts: list[str] = []
    for tick in y_ticks:
        y = sy(tick)
        grid_parts.append(
            f'<line x1="{plot_l}" y1="{y:.2f}" x2="{plot_r}" y2="{y:.2f}" stroke="#ffffff" stroke-opacity="{0.14 if tick == 0 else 0.06}" stroke-width="1" stroke-dasharray="{"" if tick == 0 else "3 5"}"/>'
            f'<text class="mono" x="{plot_l - 14}" y="{y + 3.5:.2f}" text-anchor="end" font-size="10.5" fill="#7c86ad">{esc(fmt_compact(tick))}</text>'
        )

    x_tick_count = 5
    with_time = (end - start) <= timedelta(days=2)
    for index in range(x_tick_count):
        ratio = index / (x_tick_count - 1)
        moment = start + timedelta(seconds=span_seconds * ratio)
        x = plot_l + ratio * plot_w
        anchor = "start" if index == 0 else ("end" if index == x_tick_count - 1 else "middle")
        grid_parts.append(
            f'<line x1="{x:.2f}" y1="{plot_t}" x2="{x:.2f}" y2="{plot_b}" stroke="#ffffff" stroke-opacity="0.035" stroke-width="1"/>'
            f'<text class="mono" x="{x:.2f}" y="{plot_b + 22}" text-anchor="{anchor}" font-size="10.5" fill="#7c86ad">{esc(fmt_tick(moment, with_time))}</text>'
        )

    # ----- chart: line, area, dots ---------------------------------------
    chart_parts: list[str] = []
    y_base = sy(0)
    x_start = sx(start)
    x_end = sx(end)

    if total:
        commands = [f"M {x_start:.2f} {y_base:.2f}"]
        for moment, value in series:
            commands.append(f"H {sx(moment):.2f} V {sy(value):.2f}")
        commands.append(f"H {x_end:.2f}")
        line_path = " ".join(commands)
        area_path = line_path + f" V {y_base:.2f} H {x_start:.2f} Z"

        chart_parts.append(
            f'<path class="sk-area" d="{area_path}" fill="url(#areaFill)"/>'
        )
        # Soft neon bloom under the crisp line.
        chart_parts.append(
            f'<path class="sk-line sk-breathe" d="{line_path}" fill="none" stroke="url(#lineStroke)" stroke-width="7" stroke-linecap="round" stroke-linejoin="round" opacity="0.35" filter="url(#blurGlow)" pathLength="1"/>'
        )
        chart_parts.append(
            f'<path class="sk-line" d="{line_path}" fill="none" stroke="url(#lineStroke)" stroke-width="3" stroke-linecap="round" stroke-linejoin="round" pathLength="1"/>'
        )

        # Individual star markers (only for readable volumes).
        if total <= 80:
            dot_delay_base = 0.55
            dot_step = min(0.07, 1.9 / max(total - 1, 1))
            for index, (moment, value) in enumerate(series[:-1]):
                delay = dot_delay_base + index * dot_step
                chart_parts.append(
                    f'<circle class="sk-dot" cx="{sx(moment):.2f}" cy="{sy(value):.2f}" r="3.2" fill="#0a0b1a" stroke="#a78bfa" stroke-width="1.8" style="animation-delay:{delay:.2f}s"/>'
                )

        last_x, last_y = sx(series[-1][0]), sy(series[-1][1])
        # Pulsing beacon on the latest star count.
        chart_parts.append(
            f'<circle cx="{last_x:.2f}" cy="{last_y:.2f}" r="6" fill="none" stroke="#22d3ee" stroke-width="2">'
            f'<animate attributeName="r" values="6;22" dur="2.4s" repeatCount="indefinite"/>'
            f'<animate attributeName="opacity" values="0.85;0" dur="2.4s" repeatCount="indefinite"/>'
            f'</circle>'
        )
        chart_parts.append(
            f'<circle class="sk-dot" cx="{last_x:.2f}" cy="{last_y:.2f}" r="9" fill="#22d3ee" opacity="0.22" style="animation-delay:1.9s"/>'
            f'<circle class="sk-dot" cx="{last_x:.2f}" cy="{last_y:.2f}" r="5" fill="#f8fafc" stroke="#22d3ee" stroke-width="2.5" style="animation-delay:1.9s"/>'
        )
    else:
        flat_path = f"M {x_start:.2f} {y_base:.2f} H {x_end:.2f}"
        chart_parts.append(
            f'<path class="sk-line" d="{flat_path}" fill="none" stroke="url(#lineStroke)" stroke-width="3" stroke-linecap="round" opacity="0.55" pathLength="1"/>'
        )
        chart_parts.append(
            f'<g class="sk-rise" style="animation-delay:0.9s">'
            f'<text class="sans" x="{(plot_l + plot_r) / 2:.0f}" y="{(plot_t + plot_b) / 2 - 6:.0f}" text-anchor="middle" font-size="18" font-weight="700" fill="#e8eaf6">★  No stars yet — be the first to light it up</text>'
            f'<text class="sans" x="{(plot_l + plot_r) / 2:.0f}" y="{(plot_t + plot_b) / 2 + 20:.0f}" text-anchor="middle" font-size="12" fill="#8b93b8">Star the repository and watch the graph grow</text>'
            f'</g>'
        )

    # ----- footer ---------------------------------------------------------
    updated = f"{fmt_full_day(now)} · {now:%H:%M} UTC"
    footer_left = f"Source: GitHub Stargazers API  ·  Updated {updated}"
    footer_right = f"github.com/{repo}"

    svg = f'''<svg xmlns="http://www.w3.org/2000/svg" width="{SVG_WIDTH}" height="{SVG_HEIGHT}" viewBox="0 0 {SVG_WIDTH} {SVG_HEIGHT}" role="img" aria-labelledby="skTitle skDesc">
  <title id="skTitle">Swiss Knife star growth — {total_label} GitHub stars</title>
  <desc id="skDesc">Cumulative GitHub star history for {repo_label}: {total_label} stars, {fmt_delta(last_24h)} in the last 24 hours, {fmt_delta(last_7d)} in the last 7 days, {fmt_delta(last_30d)} in the last 30 days.</desc>
  <defs>
    <linearGradient id="bg" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#05060f"/>
      <stop offset="0.55" stop-color="#090a1c"/>
      <stop offset="1" stop-color="#0d0a20"/>
    </linearGradient>
    <radialGradient id="glowViolet" cx="0.5" cy="0.5" r="0.5">
      <stop offset="0" stop-color="#7c3aed" stop-opacity="0.42"/>
      <stop offset="1" stop-color="#7c3aed" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="glowCyan" cx="0.5" cy="0.5" r="0.5">
      <stop offset="0" stop-color="#06b6d4" stop-opacity="0.34"/>
      <stop offset="1" stop-color="#06b6d4" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="glowPink" cx="0.5" cy="0.5" r="0.5">
      <stop offset="0" stop-color="#ec4899" stop-opacity="0.24"/>
      <stop offset="1" stop-color="#ec4899" stop-opacity="0"/>
    </radialGradient>
    <linearGradient id="titleGrad" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#67e8f9"/>
      <stop offset="0.5" stop-color="#a78bfa"/>
      <stop offset="1" stop-color="#f472b6"/>
    </linearGradient>
    <linearGradient id="lineStroke" x1="{plot_l}" y1="0" x2="{plot_r}" y2="0" gradientUnits="userSpaceOnUse">
      <stop offset="0" stop-color="#22d3ee"/>
      <stop offset="0.5" stop-color="#8b5cf6"/>
      <stop offset="1" stop-color="#f472b6"/>
    </linearGradient>
    <linearGradient id="areaFill" x1="0" y1="{plot_t}" x2="0" y2="{plot_b}" gradientUnits="userSpaceOnUse">
      <stop offset="0" stop-color="#8b5cf6" stop-opacity="0.5"/>
      <stop offset="0.55" stop-color="#22d3ee" stop-opacity="0.16"/>
      <stop offset="1" stop-color="#22d3ee" stop-opacity="0"/>
    </linearGradient>
    <linearGradient id="tileTop" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#22d3ee" stop-opacity="0.9"/>
      <stop offset="1" stop-color="#f472b6" stop-opacity="0.2"/>
    </linearGradient>
    <linearGradient id="panelFill" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#ffffff" stop-opacity="0.065"/>
      <stop offset="1" stop-color="#ffffff" stop-opacity="0.02"/>
    </linearGradient>
    <linearGradient id="sheen" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#ffffff" stop-opacity="0"/>
      <stop offset="0.5" stop-color="#ffffff" stop-opacity="0.35"/>
      <stop offset="1" stop-color="#ffffff" stop-opacity="0"/>
    </linearGradient>
    <pattern id="dotGrid" width="26" height="26" patternUnits="userSpaceOnUse">
      <circle cx="1.5" cy="1.5" r="1" fill="#ffffff" fill-opacity="0.055"/>
    </pattern>
    <filter id="blurGlow" x="-10%" y="-30%" width="120%" height="160%">
      <feGaussianBlur stdDeviation="6"/>
    </filter>
    <clipPath id="panelClip">
      <rect x="{panel_x}" y="{panel_y}" width="{panel_w}" height="{panel_h}" rx="22"/>
    </clipPath>
  </defs>

  <style>{STYLE}</style>

  <!-- Background: deep space + neon aurora blobs + subtle dot grid -->
  <rect width="{SVG_WIDTH}" height="{SVG_HEIGHT}" fill="url(#bg)"/>
  <circle cx="150" cy="40" r="340" fill="url(#glowViolet)"/>
  <circle cx="900" cy="120" r="320" fill="url(#glowCyan)"/>
  <circle cx="520" cy="560" r="360" fill="url(#glowPink)"/>
  <rect width="{SVG_WIDTH}" height="{SVG_HEIGHT}" fill="url(#dotGrid)"/>
  <rect x="0.5" y="0.5" width="{SVG_WIDTH - 1}" height="{SVG_HEIGHT - 1}" rx="24" fill="none" stroke="#ffffff" stroke-opacity="0.08"/>

  <!-- Header -->
  <g class="sk-rise" style="animation-delay:0.02s">
    <text class="sans" x="56" y="50" font-size="12.5" font-weight="800" letter-spacing="4.2" fill="url(#titleGrad)">STAR GROWTH</text>
  </g>
  <g class="sk-rise" style="animation-delay:0.08s">
    <rect x="{plot_r - 164}" y="{panel_y + 10}" width="160" height="23" rx="11.5" fill="#22d3ee" fill-opacity="0.09" stroke="#22d3ee" stroke-opacity="0.35"/>
    <circle cx="{plot_r - 149}" cy="{panel_y + 21.5}" r="3.5" fill="#22d3ee">
      <animate attributeName="opacity" values="1;0.25;1" dur="1.8s" repeatCount="indefinite"/>
    </circle>
    <text class="sans" x="{plot_r - 139}" y="{panel_y + 25}" font-size="9" font-weight="700" letter-spacing="1.4" fill="#a5f3fc">LIVE · AUTO 6H</text>
  </g>

  <!-- Total stars -->
  <g class="sk-rise" style="animation-delay:0.12s">
    <text class="mono" x="54" y="124" font-size="{total_font}" font-weight="800" fill="#f8fafc" letter-spacing="-1.5">{total_label}</text>
    <text class="sans" x="{stars_word_x:.0f}" y="122" font-size="15" font-weight="600" fill="#a5b4fc">stars</text>
    <text class="sans" x="56" y="151" font-size="11.5" fill="#8b93b8">{esc(subtitle)}</text>
  </g>

  <!-- Growth stat tiles -->
  {''.join(tile_parts)}

  <!-- Chart glass panel -->
  <g class="sk-sheen">
    <rect x="{panel_x}" y="{panel_y}" width="{panel_w}" height="{panel_h}" rx="22" fill="url(#panelFill)" stroke="#ffffff" stroke-opacity="0.1"/>
    <rect x="{panel_x + 1}" y="{panel_y + 1}" width="{panel_w - 2}" height="1.5" fill="url(#sheen)"/>
  </g>
  <text class="sans" x="{plot_l}" y="{panel_y + 26}" font-size="9.5" font-weight="700" letter-spacing="1.6" fill="#8b93b8">CUMULATIVE STARS</text>
  <g clip-path="url(#panelClip)">
    {''.join(grid_parts)}
    {''.join(chart_parts)}
  </g>

  <!-- Footer -->
  <text class="sans" x="{margin_x}" y="512" font-size="10.5" fill="#7c86ad">{esc(footer_left)}</text>
  <text class="sans" x="{SVG_WIDTH - margin_x}" y="512" text-anchor="end" font-size="10.5" font-weight="600" fill="#a5b4fc">{esc(footer_right)}</text>
</svg>
'''
    return svg


# --------------------------------------------------------------------------
# Entry point
# --------------------------------------------------------------------------

def load_entries_from_file(path: str) -> list[dict]:
    with open(path, "r", encoding="utf-8") as handle:
        data = json.load(handle)
    if isinstance(data, dict):
        data = data.get("stars", data.get("stargazers", []))
    if not isinstance(data, list):
        raise RuntimeError(f"Unsupported input format in {path}")
    return [item for item in data if isinstance(item, dict)]


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Generate an animated GitHub star-history SVG.")
    parser.add_argument("--repo", default=os.environ.get("GITHUB_REPOSITORY", DEFAULT_REPO),
                        help=f"GitHub repository in owner/name form (default: {DEFAULT_REPO})")
    parser.add_argument("--output", default=DEFAULT_OUTPUT, help=f"Output SVG path (default: {DEFAULT_OUTPUT})")
    parser.add_argument("--token", default=os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN"),
                        help="GitHub token (defaults to GH_TOKEN / GITHUB_TOKEN)")
    parser.add_argument("--input", help="Read stargazer JSON from a file instead of calling the API")
    parser.add_argument("--now", help="Override the current time (ISO-8601, for testing)")
    args = parser.parse_args(argv)

    if args.repo.count("/") != 1:
        parser.error("--repo must be in owner/name form")

    if args.input:
        _log(f"Reading stargazers from {args.input}...")
        entries = load_entries_from_file(args.input)
    else:
        if not args.token:
            _log("Warning: no GH_TOKEN/GITHUB_TOKEN set — using unauthenticated GitHub API (60 req/h).")
        entries = fetch_stargazers(args.repo, args.token)

    stars = parse_starred_at(entries)
    now = datetime.fromisoformat(args.now.replace("Z", "+00:00")) if args.now else datetime.now(timezone.utc)
    if now.tzinfo is None:
        now = now.replace(tzinfo=timezone.utc)

    svg = render_svg(stars, now, args.repo)

    output_path = Path(args.output)
    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_text(svg, encoding="utf-8")
    _log(f"Wrote {output_path} ({len(stars)} stars, {len(svg):,} bytes).")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except RuntimeError as error:
        _log(f"ERROR: {error}")
        raise SystemExit(1)

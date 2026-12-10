"""Tag links to your own site so a signup can be traced to the email behind it.

``channels.email.track_links`` lists your domains. Every link to one of them
in an outgoing email gets ``?ref=sb-<prospect id>`` (the parameter name is
``channels.email.track_param``), so your site can save the ref on signup and
``sellbird export`` (its ``ref`` column) tells you who it was. One short
parameter, not a string of utm_* values: in a plain-text email the reader
sees the whole link, and a long one looks like a tracker.

A link that already carries the parameter is left alone, and so is every
link to any other site.
"""

from __future__ import annotations

import re
from urllib.parse import parse_qsl, urlsplit, urlunsplit

# A link with a scheme, or a bare www./domain link, ending before whitespace
# or a closing bracket or quote. Trailing sentence punctuation is not the link's.
_LINK_RE = re.compile(r"(?:https?://|www\.)[^\s<>\"'()\[\]]+|\b[\w-]+(?:\.[\w-]+)*\.[a-z]{2,}(?:/[^\s<>\"'()\[\]]*)?",
                      re.IGNORECASE)
_TRAILING = ".,;:!?"


def ref_for(prospect_id: str) -> str:
    return f"sb-{prospect_id}" if prospect_id else ""


def _host(link: str) -> str:
    parsed = urlsplit(link if "://" in link else "//" + link)
    return (parsed.hostname or "").lower().removeprefix("www.")


def _matches(host: str, domains: list[str]) -> bool:
    return any(host == d or host.endswith("." + d) for d in domains)


def _tag(link: str, param: str, ref: str) -> str:
    has_scheme = "://" in link
    parts = urlsplit(link if has_scheme else "//" + link)
    if any(k == param for k, _ in parse_qsl(parts.query, keep_blank_values=True)):
        return link
    query = f"{parts.query}&{param}={ref}" if parts.query else f"{param}={ref}"
    tagged = urlunsplit((parts.scheme, parts.netloc, parts.path or "/", query, parts.fragment))
    return tagged if has_scheme else tagged.removeprefix("//")


def tag_links(body: str, domains: list[str], prospect_id: str, param: str = "ref") -> str:
    """``body`` with every link to ``domains`` tagged for ``prospect_id``."""
    domains = [d.strip().lower().removeprefix("www.") for d in (domains or []) if d.strip()]
    ref = ref_for(prospect_id)
    if not body or not domains or not ref or not param:
        return body

    def swap(m: re.Match) -> str:
        raw = m.group(0)
        if "@" in body[max(0, m.start() - 1):m.start()]:
            return raw  # the domain of an email address, not a link
        link = raw.rstrip(_TRAILING)
        tail = raw[len(link):]
        if not _matches(_host(link), domains):
            return raw
        return _tag(link, param, ref) + tail

    return _LINK_RE.sub(swap, body)

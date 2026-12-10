"""SOCIAL_VIDEO detection and the Scout's buying-signal summary."""

import asyncio
from types import SimpleNamespace

from sellbird.agents.scout import Scout
from sellbird.collectors.profile import social_video_platforms
from sellbird.signals import SIGNAL_CATALOG


def test_catalog_has_social_video():
    assert any(s["code"] == "SOCIAL_VIDEO" for s in SIGNAL_CATALOG)


def test_detects_own_channels():
    html = ('<a href="https://www.instagram.com/acmebrand/">IG</a>'
            '<a href="https://youtube.com/@AcmeBrand">YT</a>'
            '<a href="https://www.tiktok.com/@acme.brand">TT</a>')
    assert social_video_platforms(html) == ["Instagram", "YouTube", "TikTok"]


def test_ignores_posts_shares_and_plain_text():
    html = ('<a href="https://www.instagram.com/p/Cx123abc/">a post</a>'
            '<a href="https://www.instagram.com/reel/Dg1/">a reel</a>'
            '<a href="https://www.facebook.com/sharer/sharer.php?u=x">share</a>'
            "<p>Follow us on Instagram and YouTube</p>")
    assert social_video_platforms(html) == []


class _State:
    def __init__(self, rows):
        self.rows = rows

    async def get_observations(self, company_id="", limit=500, **_):
        return [r for r in self.rows if r["company_id"] == company_id]


def _scout(rows, hiring=("Video Editor",)):
    s = Scout.__new__(Scout)
    s.state = _State(rows)
    s.config = SimpleNamespace(icp=SimpleNamespace(hiring_signals=list(hiring)))
    return s


def test_buying_signals_summary():
    rows = [
        {"company_id": "c1", "signal_code": "RUNNING_META_ADS", "value_num": 1, "value_text": "",
         "observed_at": "2026-12-10"},
        {"company_id": "c1", "signal_code": "RUNNING_GOOGLE_ADS", "value_num": 0, "value_text": "",
         "observed_at": "2026-12-10"},
        {"company_id": "c1", "signal_code": "SOCIAL_VIDEO", "value_num": 2,
         "value_text": "Instagram, YouTube", "observed_at": "2026-12-10"},
        {"company_id": "c1", "signal_code": "HIRING_ROLE", "value_num": 1,
         "value_text": "Senior Video Editor", "observed_at": "2026-12-10"},
    ]
    got = asyncio.run(_scout(rows)._buying_signals("c1"))
    assert got == ["running Meta ads", "posts video on Instagram, YouTube", "hiring a video editor"]


def test_no_signals_is_empty():
    assert asyncio.run(_scout([])._buying_signals("c2")) == []

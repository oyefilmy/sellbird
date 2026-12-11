from sellbird.link_tracking import ref_for, tag_links

D = ["oyefilmy.com"]


def test_tags_scheme_and_bare_links():
    body = "Try it: https://oyefilmy.com/pricing. Or just oyefilmy.com, or www.oyefilmy.com/studio?x=1"
    out = tag_links(body, D, "abc123")
    assert "https://oyefilmy.com/pricing?ref=sb-abc123." in out
    assert "oyefilmy.com/?ref=sb-abc123," in out
    assert "www.oyefilmy.com/studio?x=1&ref=sb-abc123" in out


def test_leaves_other_sites_emails_and_tagged_links():
    body = ("See example.com and mail hello@oyefilmy.com. "
            "Already: https://oyefilmy.com/?ref=sb-old")
    assert tag_links(body, D, "abc123") == body


def test_subdomain_and_no_config():
    assert "ref=sb-p1" in tag_links("https://app.oyefilmy.com/signup", D, "p1")
    assert tag_links("https://oyefilmy.com", [], "p1") == "https://oyefilmy.com"
    assert tag_links("https://oyefilmy.com", D, "") == "https://oyefilmy.com"


def test_ref_for():
    assert ref_for("a1") == "sb-a1" and ref_for("") == ""


def test_digits_inside_links_are_not_phone_numbers():
    from sellbird.gate import find_phone_numbers
    body = ("Here's one:\nhttps://assets.oyefilmy.com/videos/1786715666673-atlas.mp4?ref=sb-abc\n"
            "Or call +1 415 555 0134.")
    assert find_phone_numbers(body) == ["+1 415 555 0134"]

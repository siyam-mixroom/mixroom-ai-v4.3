"""Identifier-only destinations; a landing visit never resolves project access."""
from html import escape
from urllib.parse import quote, urlencode, urlsplit

from .cloud_project_downloads import DownloadError
from .cloud_project_messages import COPY, language_code


def identifier(value):
    if (not isinstance(value, str) or not value or value != value.strip() or len(value) > 256
            or any(ord(c) < 32 or ord(c) == 127 for c in value) or any(c in value for c in "/\\?#")):
        raise DownloadError(400, "INVALID_REQUEST", "Invalid project destination.")
    return value


def app_destination(group_id, project_id=None):
    target = "mixroom://projects/" + quote(identifier(group_id), safe="")
    return target if project_id is None else target + "/members/" + quote(identifier(project_id), safe="")


def public_link_origin(base):
    parts = urlsplit(base)
    if (parts.scheme != "https" or not parts.hostname or parts.username or parts.password or parts.port not in (None, 443)
            or parts.path not in ("", "/") or parts.query or parts.fragment
            or any(c.isspace() for c in base)):
        raise ValueError("Project link origin is not configured.")
    return base.rstrip("/")


def https_destination(base, group_id, project_id=None, *, public_base=""):
    if public_base:
        target = public_link_origin(public_base) + "/projects/" + quote(identifier(group_id), safe="")
        return target if project_id is None else target + "/members/" + quote(identifier(project_id), safe="")
    parts = urlsplit(base)
    if (parts.scheme != "https" or not parts.netloc or parts.username or parts.password
            or parts.query or parts.fragment or any(c.isspace() for c in base)):
        raise ValueError("Project invitation origin is not configured.")
    query = {"group_id": identifier(group_id)}
    if project_id is not None:
        query["project_id"] = identifier(project_id)
    return base.rstrip("/") + "/v1/cloud-projects/open?" + urlencode(query)


def accepted_language(value):
    # Public presentation only. Never interpret this header as an account locale.
    choices = []
    for index, part in enumerate(str(value or '')[:4096].split(',')[:20]):
        pieces = part.strip().split(';')
        code = pieces[0].strip().lower().replace('_', '-').split('-')[0]
        if code not in COPY:
            continue
        try:
            quality = next((float(p.strip()[2:]) for p in pieces[1:] if p.strip().startswith('q=')), 1.0)
        except ValueError:
            continue
        if 0 < quality <= 1:
            choices.append((quality, -index, code))
    return max(choices)[2] if choices else 'en'


def landing(query, locale='en', *, link=False):
    if not isinstance(query, dict) or set(query) not in ({"group_id", "project_id"}, {"group_id"}):
        raise DownloadError(400, "INVALID_REQUEST", "Invalid project destination.")
    locale = language_code(locale)
    copy = COPY[locale]
    url = escape(app_destination(query["group_id"], query.get("project_id")), quote=True)
    body = (f'<!doctype html><html lang="{locale}"><meta charset="utf-8"><meta name="viewport" '
        f'content="width=device-width,initial-scale=1"><title>{escape(copy["open"])}</title>'
        '<style>body{font:17px system-ui;background:#151515;color:#fff;margin:0;padding:10vh 24px}'
        'main{max-width:460px;margin:auto}a{display:inline-block;padding:12px 18px;margin:12px 12px 12px 0;'
        'border:1px solid #666;border-radius:14px;color:inherit;text-decoration:none}</style><main>'
        f'<h1>{escape(copy["heading"])}</h1><p>{escape(copy["signin" if link else "invited_signin"])} '
        f'{escape(copy["check"])}</p>'
        f'<a href="{url}">{escape(copy["open"])}</a><a href="https://www.mixroom.ai/">{escape(copy["get"])}</a>'
        f'<p>{escape(copy["return"])}</p></main></html>')
    return {"statusCode": 200, "headers": {"Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store",
        "Content-Language": locale, "Vary": "Accept-Language",
        "Referrer-Policy": "no-referrer", "X-Content-Type-Options": "nosniff",
        "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'"},
        "body": body}


def share_landing(query, locale='en'):
    from .cloud_project_links import TOKEN
    if (not isinstance(query, dict) or set(query) != {"token"}
            or not isinstance(query["token"], str) or not TOKEN.fullmatch(query["token"])):
        raise DownloadError(400, "INVALID_LINK", "This project link is invalid.")
    # Reuse the generic, side-effect-free page; neither view performs a lookup.
    response = landing({"group_id": "share", "project_id": "destination"}, locale, link=True)
    old = escape(app_destination("share", "destination"), quote=True)
    url = "mixroom://share/" + quote(query["token"], safe="")
    response["body"] = response["body"].replace(old, escape(url, quote=True))
    return response

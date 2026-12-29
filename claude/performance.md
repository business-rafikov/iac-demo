# Caching and closeness to customers

Goal: 95 % of server responses below 0.5 s. A slower service raises a warning, above 2 s a critical alarm.

## Close to customers

| Customers | Pages, images, video | Servers |
|---|---|---|
| EU, UK | Nearest of the CloudFront locations worldwide | Ireland |
| US, Canada | the same | Virginia |
| Australia, New Zealand | the same | Sydney |

`<domain>` answers in the nearest CloudFront location with a redirect to the cell of the country. It does not call a server. The app asks `api.<domain>` once and remembers the answer for an hour. With [one location](locations.md), servers are far from some customers and only the cache is close. A customer who travels is sent to the home location after the login ([common-data.md](common-data.md)); a question to another location takes about 0.1 to 0.3 s.

The connection of the visitor ends at CloudFront with HTTP/3. From there the request runs over the network of AWS, with connections that are already open.

## Layers of cache

| Layer | Contents | Time |
|---|---|---|
| Browser and app | Files with a version in the name | Set by the application |
| CloudFront, media and WordPress files | Images, video, styles, scripts | 7 days unless the application says otherwise, at most 1 year |
| CloudFront, pages | Only pages with `Cache-Control: s-maxage`; separate by country and login | Set by the application, at most 1 day |
| CloudFront, `/v1/catalog/*` of the mobile API | Public catalog, separate by country and language | 60 s, at most 1 hour |
| Origin Shield (production) | One additional common cache in front of the servers | the same |
| Valkey | WordPress objects, CRM results, sessions, queues | Set by the application |
| Replica of the CRM database | RAG reads here (EU, US) | – |

For the shared layers (files and the public catalog) the application receives neither cookies nor a login. It cannot put personal data there by mistake.

Never cached: cart, checkout, customer account, `/wp-json`, other mobile API calls, webhooks.

## What the applications have to do

1. **WordPress** sends `Cache-Control: public, s-maxage=300, stale-while-revalidate=60` for pages without personal contents, and `private, no-store` for all others. Without this header **pages are not cached**: a wrong default would show one customer the page of another.
2. Pages for anonymous visitors set no cookies. Cart contents are loaded separately.
3. File names or the parameter `ver` change with the contents, then the cache never needs to be emptied.
4. Images are stored under `/media/` in modern formats and several widths (`w`, `h` and `format` are part of the cache key).
5. Videos are stored as HLS or DASH segments, so that a visitor loads only what is watched.
6. The mobile API sends `Cache-Control` for the catalog and never personal data under `/v1/catalog/`. Calls there arrive without login.

## How it is watched

Less than 50 % from the cache raises a warning ("cache-hit-ratio"). Response times of each service are in the dashboard "Services". Real times in each country have to be measured with real visitors or tests from these countries after the first deployment; this repository contains no measurements.

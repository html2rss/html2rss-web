<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://html2rss.github.io/brand/wordmark-on-dark.svg">
  <img alt="html2rss" src="https://html2rss.github.io/brand/wordmark-on-light.svg" height="48">
</picture>

# html2rss-web

The self-hosted web app for html2rss: paste a page URL, get a feed.

- Paste a page URL, get a feed. No selectors to write.
- Reads pages in 29 languages and in legacy encodings such as Shift_JIS, GBK, Big5 and Windows-125x.
- Turns podcast and media pages into feeds with audio and video enclosures.
- Switches to a real browser when a page blocks plain requests or comes back empty.
- Serves RSS or JSON Feed from your own instance.

If auto-source misses a page, Customize fixes it; YAML configs are the escape hatch. [See what html2rss handles](https://html2rss.github.io/#what-it-handles)

html2rss-web writes one JSON log line per request to stdout, with a request ID echoed in the `X-Request-Id` response header. The browser service logs JSON when `LOG_FORMAT=json`. Both can report errors to Sentry.

## Who it is for

You want to run html2rss on your own machine or server and use it through a browser. To use the Ruby library or CLI instead, see [html2rss](https://github.com/html2rss/html2rss).

## Quick start

Needs Docker.

```bash
curl -O https://raw.githubusercontent.com/html2rss/html2rss-web/main/docker-compose.quickstart.yml
docker compose -f docker-compose.quickstart.yml up -d
```

[Create your first feed](http://localhost:4000/?url=https%3A%2F%2Fgithub.com%2Fhtml2rss%2Fhtml2rss%2Freleases), then paste any listing, newsroom, or changelog URL at [`http://localhost:4000/`](http://localhost:4000/). If it asks for an access token, enter `CHANGE_ME_ADMIN_TOKEN`.

The quickstart is for evaluation and sets `AUTO_SOURCE_ENABLED=true`. That flag turns on URL-to-feed; in production it defaults to `false`, so keep it `true` in your own setup. The shipped `docker-compose.yml` sets it `true` too.

To keep it running or open it to others, use the [production setup](https://html2rss.github.io/guides/deploy/): one command, with HTTPS, updates and backups covered.

## Documentation

- [Getting started](https://html2rss.github.io/getting-started/)
- [Deployment](https://html2rss.github.io/guides/deploy/)
- [Environment variables](https://html2rss.github.io/reference/web/env-variables/)
- [Custom feeds](https://html2rss.github.io/guides/add-a-custom-feed/)

## Contributing

New here? Start at [Development setup](https://html2rss.github.io/get-involved/development-setup/): clone the workspace, run `make bootstrap` and `make doctor`.

See the [contributing guide](https://html2rss.github.io/get-involved/contributing) and [docs/README.md](docs/README.md). Everything runs in Docker (any compatible engine):

```bash
make setup
make dev
make ready   # the gate before a PR
```

## License

[MIT](LICENSE)

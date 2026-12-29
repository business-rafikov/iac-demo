#!/usr/bin/env bash
# Runs code that Terraform generates: the country router and the setup of ClickHouse servers.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
render() { (cd "$work" && terraform console <<< "base64encode($1)" | tr -d '"' | base64 -d); }

for role in server keeper; do
  [[ "$role" == server ]] && host=data-0 || host=keeper-0
  render "templatefile(\"$root/modules/clickhouse/templates/setup.sh.tftpl\", {host = \"$host\", role = \"$role\", index = 0, region = \"eu-west-1\", domain = \"clickhouse.internal.eu.example.com\", data_hosts = [\"data-0\", \"data-1\"], keeper_hosts = [\"keeper-0\", \"keeper-1\", \"keeper-2\"], image = \"registry.example.com/shop/clickhouse@sha256:0\", private_ca_arn = \"arn:aws:acm-pca:example\", secret_prefix = \"shop-eu/clickhouse\", data_retention = 90, metrics_namespace = \"ClickHouse/shop-eu\"})" > "$work/$role.sh"
  bash -n "$work/$role.sh"
  shellcheck --severity=warning "$work/$role.sh"
done

render "templatefile(\"$root/stacks/shared/templates/router.js.tftpl\", {countries = jsonencode({AU = \"au\", US = \"us\"}), default_cell = \"eu\", domain = \"example.com\"})" > "$work/router.js"
cat >> "$work/router.js" << 'JS'
const assert = require('assert');
const ask = (host, uri, country, querystring = {}) => handler({ request: {
  uri, querystring, headers: { host: { value: host }, ...(country && { 'cloudfront-viewer-country': { value: country } }) } } });
assert.equal(ask('example.com', '/a', 'AU').headers.location.value, 'https://au.example.com/a');
assert.equal(ask('www.example.com', '/', 'KE').headers.location.value, 'https://eu.example.com/');
assert.equal(ask('example.com', '/', undefined).headers.location.value, 'https://eu.example.com/');
assert.equal(ask('example.com', '//evil.test/x', 'US').headers.location.value, 'https://us.example.com/evil.test/x');
assert.equal(ask('example.com', '/s', 'US', { q: { value: 'a%20b' }, t: { value: '1', multiValue: [{ value: '1' }, { value: '2' }] } }).headers.location.value,
  'https://us.example.com/s?q=a%20b&t=1&t=2');
assert.deepEqual(JSON.parse(ask('api.example.com', '/', 'AU').body), { cell: 'au', api: 'https://api.au.example.com' });
assert.equal(ask('example.com', '/', 'constructor').headers.location.value, 'https://eu.example.com/');
console.log('router: all checks passed');
JS
node "$work/router.js"

"""Forwards one alarm from SNS to Telegram or to the on-call service (PagerDuty Events API v2).

Only environment, level, name of the alarm and a link to the runbook leave AWS. The full text
stays in the e-mail, because it can contain names of persons.
"""
import json
import os
import re
import urllib.error
import urllib.request

ICONS = {"critical": "\U0001f534", "warning": "\U0001f7e1", "business": "\U0001f535", "security": "\U0001f7e3"}


def describe(subject, message, level):
    """Reduces the different forms of alarms to the few values that are passed on."""
    alarm = {"title": "Alarm", "key": None, "resolved": False, "critical": level == "critical", "runbook": None}
    runbook = re.search(r"claude/runbooks\.md#[\w-]+", message)
    if runbook:
        alarm["runbook"] = runbook.group()
    try:
        body = json.loads(message)
    except ValueError:
        body = message

    # Metrics of applications; the subject is set in alertmanager.yaml.tftpl.
    prometheus = re.match(r"\S+ \w+ (firing|resolved): (.+)", subject or "")
    if prometheus:
        title = prometheus.group(2).strip()
        alarm.update(title=title, key=title, resolved=prometheus.group(1) == "resolved")
    elif isinstance(body, dict) and "AlarmName" in body:
        alarm.update(title=body["AlarmName"], key=body["AlarmName"], resolved=body.get("NewStateValue") == "OK")
    elif isinstance(body, dict) and body.get("detail-type") == "GuardDuty Finding":
        detail = body["detail"]
        alarm.update(title=f"{detail.get('type')} in account {detail.get('accountId')}",
                     key=detail.get("id"), critical=detail.get("severity", 0) >= 9)
    elif isinstance(body, dict) and body.get("detail", {}).get("findings"):
        finding = body["detail"]["findings"][0]
        alarm.update(title=f"{finding.get('Title')} in account {finding.get('AwsAccountId')}",
                     # GuardDuty and Security Hub report the same finding: the last part is equal.
                     key=str(finding.get("Id", "")).split("/")[-1] or None,
                     critical=finding.get("Severity", {}).get("Label") == "CRITICAL")
    elif isinstance(body, dict) and body.get("source") == "aws.sso":
        # Login with break-glass. The person is named only in the e-mail.
        detail = body.get("detail", {})
        account = (detail.get("serviceEventDetails") or {}).get("account_id") or (detail.get("requestParameters") or {}).get("accountId")
        alarm.update(title=f"Login with break-glass in account {account}", key=f"break-glass/{account}", critical=True,
                     runbook="claude/runbooks.md#emergency-access")
    elif isinstance(body, dict):
        alarm["title"] = body.get("detail-type", "Alarm")
    else:
        # Free text can name a person after the colon.
        alarm["title"] = str(body).split(":")[0]
    alarm["title"] = " ".join(alarm["title"].split())[:500]
    return alarm


def telegram(alarm, label, level, link, secret):
    icon = "\u2705" if alarm["resolved"] else ICONS.get(level, "")
    text = f"{icon} {label} {level}{' RESOLVED' if alarm['resolved'] else ''}\n{alarm['title']}"
    body = {
        "chat_id": os.environ["CHAT_ID"],
        "text": f"{text}\n{link}" if link else text,
        "link_preview_options": {"is_disabled": True},
        # Without sound: read during working hours.
        "disable_notification": alarm["resolved"] or level in ("warning", "business"),
    }
    return f"https://api.telegram.org/bot{secret}/sendMessage", body


def on_call(alarm, label, level, link, secret):
    body = {"routing_key": secret, "event_action": "resolve" if alarm["resolved"] else "trigger"}
    if alarm["key"]:
        body["dedup_key"] = f"{label}/{alarm['key']}"[:255]
    if not alarm["resolved"]:
        body["payload"] = {"summary": f"{label} {level}: {alarm['title']}", "source": label, "severity": "critical"}
        if link:
            body["links"] = [{"href": link, "text": "Runbook"}]
    return os.environ["SERVICE_URL"], body


def read_secret():
    import boto3  # part of the Lambda runtime
    value = boto3.client("secretsmanager").get_secret_value(SecretId=os.environ["SECRET_ID"])
    return value["SecretString"].strip()


def send(url, body):
    request = urllib.request.Request(url, json.dumps(body).encode(), {"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(request, timeout=10) as response:
            response.read()
    except urllib.error.HTTPError as error:
        reason = f"HTTP {error.code}"
    except Exception as error:  # noqa: BLE001
        reason = type(error).__name__
    else:
        return
    # Without the original error: it can contain the address and with it the token.
    raise RuntimeError(f"{os.environ['CHANNEL']} did not accept the alarm: {reason}")


def handler(event, _context):
    labels = json.loads(os.environ["LABELS"])
    levels = json.loads(os.environ["LEVELS"])
    for record in event["Records"]:
        sns = record["Sns"]
        label, level = labels[sns["TopicArn"]], levels[sns["TopicArn"]]
        alarm = describe(sns.get("Subject"), sns["Message"], level)
        channel = os.environ["CHANNEL"]
        if channel == "on-call" and not alarm["critical"]:
            continue
        link = f"{os.environ['REPOSITORY_URL']}/blob/main/{alarm['runbook']}" if alarm["runbook"] else None
        build = on_call if channel == "on-call" else telegram
        send(*build(alarm, label, level, link, read_secret()))
        print(f"sent to {channel}: {level}, {alarm['title']}")

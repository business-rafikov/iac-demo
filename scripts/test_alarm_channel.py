"""Tests the function that forwards alarms, without network and AWS."""
import io
import json
import os
import pathlib
import sys
import urllib.error

sys.dont_write_bytecode = True
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent / "modules/alarm-channel/function"))
import forward  # noqa: E402

os.environ.update(
    CHAT_ID="-1", SECRET_ID="s", REPOSITORY_URL="https://github.com/o/r",
    SERVICE_URL="https://events.example.com/v2/enqueue",
    LEVELS=json.dumps({"c": "critical", "w": "warning", "s": "security"}),
    LABELS=json.dumps({"c": "PRODUCTION-EU", "w": "ALL ACCOUNTS", "s": "PRODUCTION-EU"}))
forward.read_secret = lambda: "TOP-SECRET"
real_send = forward.send
sent = []
forward.send = lambda url, body: sent.append((url, body))


def run(channel, topic, message, subject=None):
    sent.clear()
    os.environ["CHANNEL"] = channel
    message = message if isinstance(message, str) else json.dumps(message)
    forward.handler({"Records": [{"Sns": {"TopicArn": topic, "Subject": subject, "Message": message}}]}, None)
    return sent[0][1] if sent else None


metric = {"AlarmName": "ecom-eu-api-5xx", "NewStateValue": "ALARM", "AlarmDescription": "Runbook: claude/runbooks.md#edge"}
page = run("on-call", "c", metric)
assert page["event_action"] == "trigger" and page["payload"]["summary"] == "PRODUCTION-EU critical: ecom-eu-api-5xx"
assert page["links"][0]["href"] == "https://github.com/o/r/blob/main/claude/runbooks.md#edge"
end = run("on-call", "c", metric | {"NewStateValue": "OK"})
assert end["event_action"] == "resolve" and end["dedup_key"] == page["dedup_key"]

chat = run("telegram", "c", metric)
assert "PRODUCTION-EU critical\necom-eu-api-5xx" in chat["text"] and not chat["disable_notification"]
assert "RESOLVED" in run("telegram", "c", metric | {"NewStateValue": "OK"})["text"]
assert run("telegram", "w", metric)["disable_notification"]
assert "ALL ACCOUNTS warning\n" in run("telegram", "w", metric)["text"]

first = run("on-call", "c", "text claude/runbooks.md#scheduler", "PRODUCTION-EU critical firing: SchedulerSilent crm")
last = run("on-call", "c", "text", "PRODUCTION-EU critical resolved: SchedulerSilent crm")
assert first["dedup_key"] == last["dedup_key"] and last["event_action"] == "resolve"

# Names of persons stay in AWS.
access = run("telegram", "c", '"Direct access in ecom-eu: StartSession by arn:aws:sts::1:assumed-role/x/jane at now"')
assert "Direct access in ecom-eu" in access["text"] and "jane" not in access["text"]

# Only critical findings wake somebody.
guard = {"detail-type": "GuardDuty Finding", "detail": {"id": "abc", "type": "T", "accountId": "1", "severity": 7}}
hub = {"detail-type": "x", "detail": {"findings": [{"Id": "arn:aws:guardduty:r:1:detector/d/finding/abc", "Title": "T", "AwsAccountId": "1", "Severity": {"Label": "CRITICAL"}}]}}
assert run("on-call", "s", guard) is None and run("telegram", "s", guard)
guard["detail"]["severity"] = 9
assert run("on-call", "s", guard)["dedup_key"] == run("on-call", "s", hub)["dedup_key"]
assert run("on-call", "s", metric) is None and run("on-call", "w", metric) is None

# A login with break-glass wakes somebody, without the name of the person.
login = {"source": "aws.sso", "detail": {"eventName": "Federate", "userIdentity": {"userName": "jane"},
                                         "serviceEventDetails": {"role_name": "x", "account_id": "42"}}}
page = run("on-call", "s", login)
assert "Login with break-glass in account 42" in page["payload"]["summary"] and "jane" not in json.dumps(page)
assert page["links"][0]["href"].endswith("runbooks.md#emergency-access")


def refuse(*_args, **_kwargs):
    raise urllib.error.HTTPError("https://api.telegram.org/botTOP-SECRET/sendMessage", 401, "TOP-SECRET", {}, io.BytesIO())


forward.urllib.request.urlopen = refuse
try:
    real_send("https://api.telegram.org/botTOP-SECRET/sendMessage", {})
    sys.exit("A refused message must be an error")
except RuntimeError as error:
    assert "TOP-SECRET" not in str(error) and "401" in str(error)
print("alarm channel: all checks passed")

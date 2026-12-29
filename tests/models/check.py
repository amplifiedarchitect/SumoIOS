#!/usr/bin/env python3
# Copyright 2026 Amplified Architect
"""Reads what the models' check printed and signs its Bedrock request again with botocore, Amazon's own library.

  check.py OUTPUT      needs `pip install botocore`"""
import datetime
import json
import sys

from botocore.auth import SigV4Auth
from botocore.awsrequest import AWSRequest
from botocore.credentials import Credentials

KEY = Credentials("AKIDEXAMPLE", "wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY", "session/token+1=")

line = next(line for line in open(sys.argv[1]) if line.startswith("SIGNED "))
ours = json.loads(line[7:])
headers = {k.lower(): v for k, v in ours["headers"].items()}


class Then(datetime.datetime):
    """The moment of our signature."""

    @classmethod
    def utcnow(cls):
        return datetime.datetime.strptime(headers["x-amz-date"], "%Y%m%dT%H%M%SZ")

    @classmethod
    def now(cls, tz=None):
        return cls.utcnow().replace(tzinfo=tz)


import botocore.auth  # noqa: E402
import botocore.compat  # noqa: E402

for module in (botocore.auth, botocore.compat):
    if hasattr(module, "datetime"):
        module.datetime = Then if isinstance(module.datetime, type) else type("m", (), {"datetime": Then, "timezone": datetime.timezone})
    if hasattr(module, "get_current_datetime"):
        module.get_current_datetime = lambda remove_tzinfo=True: Then.utcnow()

request = AWSRequest("POST", ours["url"], {"content-type": headers["content-type"]}, ours["body"].encode())
SigV4Auth(KEY, "bedrock", "us-east-1").add_auth(request)
same = request.headers["Authorization"] == headers["authorization"]
print("ok    Amazon signs it the same way" if same else f"FAIL  ours   {headers['authorization']}\n      Amazon {request.headers['Authorization']}")
sys.exit(not same)

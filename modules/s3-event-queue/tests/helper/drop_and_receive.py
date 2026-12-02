"""Put one object in a bucket, then wait for its S3 event message on the queue. Exit 1 if it never arrives."""
import json
import sys
from urllib.parse import unquote_plus

import boto3

endpoint, bucket, queue_url, key = sys.argv[1:5]
s3 = boto3.client("s3", endpoint_url=endpoint)
sqs = boto3.client("sqs", endpoint_url=endpoint)

# Moto sends an s3:TestEvent when the notification is created; the loop below skips anything that is not our key.
s3.put_object(Bucket=bucket, Key=key, Body=b"hello")

# S3 URL-encodes object keys in event payloads (incoming/a b.txt arrives as incoming%2Fa+b.txt), so decode first.
for _ in range(5):
    resp = sqs.receive_message(QueueUrl=queue_url, MaxNumberOfMessages=10, WaitTimeSeconds=1)
    for msg in resp.get("Messages", []):
        body = json.loads(msg["Body"])
        for rec in body.get("Records", []):
            if rec["s3"]["bucket"]["name"] == bucket and unquote_plus(rec["s3"]["object"]["key"]) == key:
                print(f"received {rec['eventName']} for {bucket}/{key}")
                sys.exit(0)
print(f"no message for {bucket}/{key} arrived", file=sys.stderr)
sys.exit(1)

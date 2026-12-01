"""A tiny key-value API on DynamoDB, behind an API Gateway HTTP API (payload format 2.0).

    GET /items/{id}   returns the stored item as JSON, or 404
    PUT /items/{id}   stores the JSON object in the request body under that id

The table name comes from the TABLE_NAME environment variable and the key attribute from TABLE_HASH_KEY.
The function's IAM role allows only GetItem and PutItem on that one table.
"""
import json
import os
import time

import boto3

# Created outside the handler so a warm invocation reuses the connection.
_table = boto3.resource("dynamodb").Table(os.environ["TABLE_NAME"])
_HASH_KEY = os.environ.get("TABLE_HASH_KEY", "id")
_TTL_ATTRIBUTE = os.environ.get("TABLE_TTL_ATTRIBUTE", "")
_TTL_SECONDS = int(os.environ.get("ITEM_TTL_SECONDS", "0"))


def _response(status, body):
    return {
        "statusCode": status,
        "headers": {"content-type": "application/json"},
        "body": json.dumps(body, default=str),
    }


def handler(event, context):
    method = event["requestContext"]["http"]["method"]
    item_id = (event.get("pathParameters") or {}).get("id")
    if not item_id:
        return _response(400, {"error": "missing id"})

    if method == "GET":
        found = _table.get_item(Key={_HASH_KEY: item_id}).get("Item")
        if found is None:
            return _response(404, {"error": "not found"})
        return _response(200, found)

    if method == "PUT":
        try:
            payload = json.loads(event.get("body") or "{}")
        except json.JSONDecodeError:
            return _response(400, {"error": "body must be JSON"})
        if not isinstance(payload, dict):
            return _response(400, {"error": "body must be a JSON object"})
        # The path decides the key: a body that carries a different id cannot overwrite another item.
        payload[_HASH_KEY] = item_id
        if _TTL_ATTRIBUTE and _TTL_SECONDS > 0:
            payload[_TTL_ATTRIBUTE] = int(time.time()) + _TTL_SECONDS
        _table.put_item(Item=payload)
        return _response(200, {"stored": item_id})

    return _response(405, {"error": "method not allowed"})

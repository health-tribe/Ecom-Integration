"""Isolated SQS CHIA provisioning worker: never activates canonical mappings."""
import os
from chia_jobs.runtime import enabled, database_connection
from chia_jobs.worker import execute_one


def _execute_rotation(rotation_id):
    if not enabled() or os.environ.get('CHIA_PROVISION_ONLY_ENABLED') != 'true':
        raise RuntimeError('CHIA provisioning disabled')
    pool_id = os.environ.get('COGNITO_USER_POOL_ID')
    if pool_id != 'ap-south-1_GS58zvUjh':
        raise RuntimeError('Unexpected Cognito pool')
    from services.chia_rotation_executor import resolve_verified_rotation_mobile
    from services.chia_rotation_store import PostgresRotationStore
    from services.chia_rotation_provisioning import reconcile_rotation
    import boto3
    phone, canonical_id = resolve_verified_rotation_mobile(
        connection_factory=database_connection, rotation_id=rotation_id)
    # Re-read durable owner and enforce ownership before any Cognito operation.
    store = PostgresRotationStore(database_connection)
    reservation = store.validate_reservation(rotation_id)
    if str(reservation.canonical_user_id) != str(canonical_id):
        raise RuntimeError('Canonical owner mismatch')
    cognito = boto3.client('cognito-idp', region_name='ap-south-1')
    return reconcile_rotation(store=store, cognito=cognito, pool_id=pool_id,
                              rotation_id=rotation_id, verified_mobile=phone)


def handler(event, context):
    if not enabled() or os.environ.get('CHIA_PROVISION_ONLY_ENABLED') != 'true':
        raise RuntimeError('CHIA provisioning disabled')
    failures = []
    for record in event.get('Records', []):
        try:
            execute_one(record['body'], _execute_rotation)
        except Exception:
            failures.append({'itemIdentifier': record['messageId']})
    return {'batchItemFailures': failures}

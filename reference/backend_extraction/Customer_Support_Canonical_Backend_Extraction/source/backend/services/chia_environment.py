"""Approved CHIA Cognito pool/client pairs. No caller-defined pairs accepted."""
APPROVED_CHIA_CLIENTS = frozenset({
    ('ap-south-1_2VgUbt450', '7edqre6h7kr3p8g2kubtgg3t0e'),
    ('ap-south-1_GS58zvUjh', '53oiehd1bqdnk2esug9o6h2n0a'),
})


def assert_chia_environment(pool_id: str, client_id: str) -> None:
    if (pool_id, client_id) not in APPROVED_CHIA_CLIENTS:
        raise ValueError('Unapproved CHIA Cognito pool/client pair')

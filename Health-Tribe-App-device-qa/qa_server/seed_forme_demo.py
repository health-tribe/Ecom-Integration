"""Idempotent local QA seed & removal script for FORME Nutrition demo records.

Usage:
  Seed / update idempotently:
    ./shopify/.venv/bin/python Health-Tribe-App-device-qa/qa_server/seed_forme_demo.py

  Remove FORME demo brand, products, SKUs, and campaigns:
    ./shopify/.venv/bin/python Health-Tribe-App-device-qa/qa_server/seed_forme_demo.py --remove
"""
from __future__ import annotations

import argparse
import gc
import json
import os
from pathlib import Path
from typing import Any

QA_SERVER_DIR = Path(__file__).resolve().parent
DEMO_FIXTURE_PATH = QA_SERVER_DIR / "qa_forme_demo.json"
COMMERCE_ASSETS_DIR = QA_SERVER_DIR.parent / "assets" / "images" / "commerce"


def build_forme_demo_payload() -> dict[str, Any]:
    """Return canonical, deterministic QA fixture for FORME Nutrition."""
    return {
        "schema_version": 1,
        "environment": "LOCAL_QA",
        "brand": {
            "id": "DEMO_FORME",
            "brand_code": "DEMO_FORME",
            "brand_name": "FORME Nutrition",
            "partner_id": "partner-1",
            "seller_name": "PureFuel Wellness",
            "published_in_production": False,
        },
        "categories": [
            {
                "id": "SPORTS_NUTRITION",
                "code": "SPORTS_NUTRITION",
                "name": "Sports Nutrition",
                "subcategories": ["BCAA / Amino Acids"],
            },
            {
                "id": "HEALTHY_SNACKS",
                "code": "HEALTHY_SNACKS",
                "name": "Healthy Snacks",
                "subcategories": ["Protein Bars"],
            },
        ],
        "products": [
            {
                "id": "DEMO_FORME_BCAA",
                "product_code": "DEMO_FORME_BCAA",
                "name": "FORME Nutrition BCAA – Citrus Lime",
                "brand_id": "DEMO_FORME",
                "brand_name": "FORME Nutrition",
                "category_code": "SPORTS_NUTRITION",
                "category_name": "Sports Nutrition",
                "subcategory": "BCAA / Amino Acids",
                "subtitle": "Sports Nutrition • BCAA / Amino Acids • Citrus Lime · 300 g (30 Servings)",
                "description": "Citrus lime flavoured amino acid supplement in a 300 g pack.",
                "media": [
                    "/qa-media/forme_bcaa_product.webp",
                    "/qa-media/forme_bcaa_campaign.webp",
                ],
                "low_stock_threshold": 5,
                "coin_redemption_enabled": True,
                "skus": [
                    {
                        "listing_id": "DEMO_FORME_BCAA_CL_300G",
                        "sku_id": "DEMO_FORME_BCAA_CL_300G",
                        "sku_code": "DEMO_FORME_BCAA_CL_300G",
                        "variant_name": "Citrus Lime · 300 g (30 Servings)",
                        "selling_price_paise": 119900,
                        "mrp_paise": 149900,
                        "available_stock": 100,
                        "stock_display_status": "IN_STOCK",
                        "max_redeemable_gold_coins": 50,
                        "coin_benefit_paise": 5000,
                        "effective_price_paise": 114900,
                        "purchase_reward": {
                            "reward_type": "GOLD",
                            "estimated_coins": 20,
                            "summary_label": "Earn 20 Gold Coins",
                        },
                        "configured_sku_attributes": [
                            {"label": "Flavour", "value": "Citrus Lime", "unit": ""},
                            {"label": "Pack size", "value": "300 g", "unit": ""},
                            {"label": "Servings", "value": "30", "unit": ""},
                        ],
                    }
                ],
                "configured_sections": [
                    {
                        "section_label": "Product Details",
                        "items": [
                            {"label": "Brand", "data_type": "TEXT", "value": "FORME Nutrition"},
                            {"label": "Category", "data_type": "TEXT", "value": "Sports Nutrition"},
                            {"label": "Subcategory", "data_type": "TEXT", "value": "BCAA / Amino Acids"},
                            {"label": "Flavour", "data_type": "TEXT", "value": "Citrus Lime"},
                            {"label": "Pack size", "data_type": "TEXT", "value": "300 g (30 servings)"},
                        ],
                    }
                ],
                "applicable_offers": [],
            },
            {
                "id": "DEMO_FORME_PROTEIN_BAR",
                "product_code": "DEMO_FORME_PROTEIN_BAR",
                "name": "FORME Nutrition Protein Bar – Dark Chocolate Crunch",
                "brand_id": "DEMO_FORME",
                "brand_name": "FORME Nutrition",
                "category_code": "HEALTHY_SNACKS",
                "category_name": "Healthy Snacks",
                "subcategory": "Protein Bars",
                "subtitle": "Healthy Snacks • Chocolate Protein Bar • Protein Bars • Dark Chocolate Crunch · Single bar",
                "description": "Dark chocolate flavoured protein bar with a crunchy centre.",
                "media": [
                    "/qa-media/forme_protein_bar_product.webp",
                    "/qa-media/forme_protein_bar_campaign.webp",
                ],
                "low_stock_threshold": 5,
                "coin_redemption_enabled": True,
                "skus": [
                    {
                        "listing_id": "DEMO_FORME_PB_DCC",
                        "sku_id": "DEMO_FORME_PB_DCC",
                        "sku_code": "DEMO_FORME_PB_DCC",
                        "variant_name": "Dark Chocolate Crunch · Single bar",
                        "selling_price_paise": 11900,
                        "mrp_paise": 14900,
                        "available_stock": 200,
                        "stock_display_status": "IN_STOCK",
                        "max_redeemable_gold_coins": 10,
                        "coin_benefit_paise": 1000,
                        "effective_price_paise": 10900,
                        "purchase_reward": {
                            "reward_type": "GOLD",
                            "estimated_coins": 5,
                            "summary_label": "Earn 5 Gold Coins",
                        },
                        "configured_sku_attributes": [
                            {"label": "Flavour", "value": "Dark Chocolate Crunch", "unit": ""},
                            {"label": "Pack configuration", "value": "Single bar", "unit": ""},
                        ],
                    }
                ],
                "configured_sections": [
                    {
                        "section_label": "Product Details",
                        "items": [
                            {"label": "Brand", "data_type": "TEXT", "value": "FORME Nutrition"},
                            {"label": "Category", "data_type": "TEXT", "value": "Healthy Snacks"},
                            {"label": "Subcategory", "data_type": "TEXT", "value": "Protein Bars"},
                            {"label": "Flavour", "data_type": "TEXT", "value": "Dark Chocolate Crunch"},
                            {"label": "Pack configuration", "data_type": "TEXT", "value": "Single bar"},
                        ],
                    }
                ],
                "applicable_offers": [],
            },
        ],
        "campaigns": [
            {
                "id": "DEMO_FORME_BCAA_DISCOVERY",
                "campaign_code": "DEMO_FORME_BCAA_DISCOVERY",
                "campaign_name": "Fuel Your Next Move",
                "title": "Fuel Your Next Move",
                "subtitle": "FORME Nutrition BCAA – Citrus Lime",
                "brand": "FORME Nutrition",
                "brand_id": "DEMO_FORME",
                "banner_path": "/qa-media/forme_bcaa_campaign.webp",
                "product_path": "/qa-media/forme_bcaa_product.webp",
                "cta_text": "Explore BCAA",
                "offer_price": 1199,
                "original_price": 1499,
                "discount_label": "20% OFF",
                "target_type": "product",
                "target_product_id": "DEMO_FORME_BCAA",
                "linked_product_ids": ["DEMO_FORME_BCAA"],
                "environment": "LOCAL_QA",
            },
            {
                "id": "DEMO_FORME_PROTEIN_BAR_DISCOVERY",
                "campaign_code": "DEMO_FORME_PROTEIN_BAR_DISCOVERY",
                "campaign_name": "Make Every Bite Count",
                "title": "Make Every Bite Count",
                "subtitle": "FORME Nutrition Protein Bar – Dark Chocolate Crunch",
                "brand": "FORME Nutrition",
                "brand_id": "DEMO_FORME",
                "banner_path": "/qa-media/forme_protein_bar_campaign.webp",
                "product_path": "/qa-media/forme_protein_bar_product.webp",
                "cta_text": "Explore Protein Bar",
                "offer_price": 119,
                "original_price": 149,
                "discount_label": "20% OFF",
                "target_type": "product",
                "target_product_id": "DEMO_FORME_PROTEIN_BAR",
                "linked_product_ids": ["DEMO_FORME_PROTEIN_BAR"],
                "environment": "LOCAL_QA",
            },
        ],
        "demo_orders": [
            {
                "order_id": "ord-forme-bcaa-1",
                "order_reference": "#HT-FORME-101",
                "product_id": "DEMO_FORME_BCAA",
                "product_name": "FORME Nutrition BCAA – Citrus Lime",
                "sku_id": "DEMO_FORME_BCAA_CL_300G",
                "total_paid": "1199.00",
                "batch_number": "QA-FORME-BCAA-01",
            },
            {
                "order_id": "ord-forme-bar-1",
                "order_reference": "#HT-FORME-102",
                "product_id": "DEMO_FORME_PROTEIN_BAR",
                "product_name": "FORME Nutrition Protein Bar – Dark Chocolate Crunch",
                "sku_id": "DEMO_FORME_PB_DCC",
                "total_paid": "119.00",
                "batch_number": "QA-FORME-PB-01",
            },
        ],
    }


def seed_forme_demo() -> dict[str, Any]:
    """Write or idempotently refresh `qa_forme_demo.json`."""
    payload = build_forme_demo_payload()
    tmp = DEMO_FIXTURE_PATH.with_suffix(".tmp")
    tmp.write_text(json.dumps(payload, indent=2), encoding="utf-8")
    os.replace(tmp, DEMO_FIXTURE_PATH)
    return payload


def remove_forme_demo() -> bool:
    """Remove `qa_forme_demo.json` cleanly without altering source assets or production files."""
    if DEMO_FIXTURE_PATH.exists():
        DEMO_FIXTURE_PATH.unlink()
        return True
    return False


def load_forme_demo() -> dict[str, Any] | None:
    """Load `qa_forme_demo.json` if present."""
    if not DEMO_FIXTURE_PATH.exists():
        return None
    try:
        return json.loads(DEMO_FIXTURE_PATH.read_text(encoding="utf-8"))
    except Exception:
        return None


def apply_forme_support_attribution() -> None:
    """Register FORME demo brand, products, SKUs & orders on in-memory reference adapters."""
    data = load_forme_demo()
    if not data:
        return
    try:
        from customer_support.domain.enums import EntityType
        from customer_support.integrations.reference_adapters import (
            InMemoryReferenceCatalogAttributionProvider,
            InMemoryReferenceIdentityProvider,
            InMemoryReferenceOrderContextProvider,
            InMemoryReferencePartnerProvider,
        )
    except Exception:
        return

    brand = data["brand"]
    cat_attrs = [
        o for o in gc.get_objects() if isinstance(o, InMemoryReferenceCatalogAttributionProvider)
    ]
    idents = [o for o in gc.get_objects() if isinstance(o, InMemoryReferenceIdentityProvider)]
    orders_prov = [
        o for o in gc.get_objects() if isinstance(o, InMemoryReferenceOrderContextProvider)
    ]
    partners = [o for o in gc.get_objects() if isinstance(o, InMemoryReferencePartnerProvider)]

    for order_entry in data.get("demo_orders", []):
        oid = order_entry["order_id"]
        for cat_attr in cat_attrs:
            cat_attr.register_attribution(
                EntityType.ORDER,
                oid,
                brand_id=brand["id"],
                brand_name=brand["brand_name"],
                product_id=order_entry["product_id"],
                product_name=order_entry["product_name"],
                sku_id=order_entry["sku_id"],
                batch_number=order_entry["batch_number"],
                partner_id=brand["partner_id"],
                fulfilment_provider="LOCAL_QA",
                shipment_id=f"ship-{oid}",
            )
        for cust_id in ("cust-demo-1", "cust-demo-2"):
            for ident in idents:
                ident.register_entity(cust_id, EntityType.ORDER, oid)
            for op in orders_prov:
                op.register_order(
                    cust_id,
                    oid,
                    order_reference=order_entry["order_reference"],
                    total_paid=order_entry["total_paid"],
                    remaining_refundable=order_entry["total_paid"],
                    lines=[
                        {
                            "line_id": f"ln-{oid}",
                            "sku": order_entry["sku_id"],
                            "qty": 1,
                            "partner_id": brand["partner_id"],
                        }
                    ],
                )
                op._orders[(cust_id, oid)]["status"] = "DELIVERED"
                op._orders[(cust_id, oid)]["partner_id"] = brand["partner_id"]
        for p in partners:
            p.register_order_attribution(
                oid,
                partner_id=brand["partner_id"],
                provider="LOCAL_QA",
                connection_id="qa-conn-forme",
            )


def _main() -> int:
    parser = argparse.ArgumentParser(description="Manage FORME Nutrition local QA demo records.")
    parser.add_argument(
        "--remove",
        action="store_true",
        help="Remove FORME Nutrition demo brand, products, SKUs, and campaigns.",
    )
    args = parser.parse_args()
    if args.remove:
        removed = remove_forme_demo()
        print(f"FORME_DEMO_REMOVED={removed} PATH={DEMO_FIXTURE_PATH}")
        return 0
    seeded = seed_forme_demo()
    products = [(p["id"], p["skus"][0]["sku_code"]) for p in seeded["products"]]
    campaigns = [c["id"] for c in seeded["campaigns"]]
    print(f"FORME_DEMO_SEEDED brand={seeded['brand']['id']} products={products} campaigns={campaigns}")
    return 0


if __name__ == "__main__":
    raise SystemExit(_main())

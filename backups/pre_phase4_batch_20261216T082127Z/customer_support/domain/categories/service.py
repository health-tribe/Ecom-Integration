"""Phase 1B CategoryService enforcing CAT-01..CAT-08 and declarative form validation."""
from typing import Any, Dict, List, Optional, Tuple
import uuid

from customer_support.domain.enums import (
    DomainCategory,
    EntityType,
    FormFieldType,
    Priority,
    Severity,
    SupportRole,
)
from customer_support.domain.errors import (
    AuthorizationDeniedError,
    EntityNotFoundError,
    PolicyViolationError,
    ValidationError,
)
from customer_support.domain.models import SupportPrincipal, TicketCreateRequest
from customer_support.domain.phase1b_models import (
    FormFieldDef,
    FormSchemaDef,
    TicketCategory,
    evaluate_declarative_condition,
    reject_executable_payload,
)
from customer_support.middleware.audit import build_audit_entry, utc_now_iso
from customer_support.middleware.authorization import (
    INTERNAL_AGENT_ROLES,
    SUPERVISOR_AND_ADMIN_ROLES,
    require_human_principal,
    require_roles,
)
from customer_support.persistence.phase1b_repositories import Phase1BRepository


class CategoryService:
    """Hierarchical ticket category and form-schema validation service."""

    def __init__(self, repository: Phase1BRepository) -> None:
        self.repository = repository

    async def create_category(
        self,
        principal: Optional[SupportPrincipal],
        *,
        code: str,
        name: str,
        domain_category: DomainCategory,
        default_priority: Priority,
        default_severity: Severity,
        parent_id: Optional[str] = None,
        description: Optional[str] = None,
        default_queue_id: Optional[str] = None,
        default_policy_id: Optional[str] = None,
        form_schema: Optional[Dict[str, Any]] = None,
        evidence_required: bool = False,
        is_customer_visible: bool = True,
        is_internal_only: bool = False,
        is_safety_critical: bool = False,
        display_order: int = 0,
        metadata: Optional[Dict[str, Any]] = None,
        category_id: Optional[str] = None,
        correlation_id: Optional[str] = None,
    ) -> TicketCategory:
        verified = require_roles(principal, SUPERVISOR_AND_ADMIN_ROLES)
        corr = correlation_id or uuid.uuid4().hex
        existing_code = await self.repository.get_category_by_code(code)
        if existing_code is not None:
            raise ValidationError(f"Duplicate category code: {code}")

        level = 1
        if parent_id is not None:
            parent = await self.repository.get_category(parent_id)
            if parent is None:
                raise EntityNotFoundError(f"Parent category not found: {parent_id}")
            level = parent.level + 1
            if level > 5:
                raise ValidationError("Category hierarchy exceeds maximum depth of 5")

        schema_obj = FormSchemaDef.from_dict(form_schema) if form_schema is not None else None
        if metadata is not None:
            reject_executable_payload(metadata, label="category.metadata")

        cid = category_id or f"cat_{uuid.uuid4().hex[:12]}"
        now = utc_now_iso()
        category = TicketCategory(
            id=cid,
            code=code,
            name=name,
            parent_id=parent_id,
            level=level,
            domain_category=domain_category,
            default_priority=default_priority,
            default_severity=default_severity,
            description=description,
            default_queue_id=default_queue_id,
            default_policy_id=default_policy_id,
            form_schema=schema_obj,
            form_schema_version=schema_obj.version if schema_obj else 1,
            evidence_required=evidence_required or (schema_obj.evidence_required if schema_obj else False),
            is_customer_visible=is_customer_visible,
            is_internal_only=is_internal_only,
            is_safety_critical=is_safety_critical,
            active=True,
            display_order=display_order,
            metadata=dict(metadata or {}),
            created_at=now,
            updated_at=now,
        )
        audit = build_audit_entry(
            principal=verified,
            action="CATEGORY_CREATED",
            entity_type="TICKET_CATEGORY",
            entity_id=cid,
            correlation_id=corr,
            diff={"code": code, "parent_id": parent_id, "level": level},
        )
        return await self.repository.create_category(category, audit_entry=audit)

    async def update_category(
        self,
        principal: Optional[SupportPrincipal],
        category_id: str,
        *,
        name: Optional[str] = None,
        parent_id: Optional[str] = None,
        clear_parent: bool = False,
        default_priority: Optional[Priority] = None,
        default_severity: Optional[Severity] = None,
        description: Optional[str] = None,
        default_queue_id: Optional[str] = None,
        default_policy_id: Optional[str] = None,
        form_schema: Optional[Dict[str, Any]] = None,
        evidence_required: Optional[bool] = None,
        is_customer_visible: Optional[bool] = None,
        is_internal_only: Optional[bool] = None,
        is_safety_critical: Optional[bool] = None,
        active: Optional[bool] = None,
        display_order: Optional[int] = None,
        metadata: Optional[Dict[str, Any]] = None,
        correlation_id: Optional[str] = None,
    ) -> TicketCategory:
        verified = require_roles(principal, SUPERVISOR_AND_ADMIN_ROLES)
        corr = correlation_id or uuid.uuid4().hex
        current = await self.repository.get_category(category_id)
        if current is None:
            raise EntityNotFoundError(f"Category not found: {category_id}")

        target_parent_id = None if clear_parent else (parent_id if parent_id is not None else current.parent_id)
        level = 1
        if target_parent_id is not None:
            if target_parent_id == category_id:
                raise ValidationError("Circular category hierarchy rejected (self-parent)")
            await self._assert_no_parent_cycle(category_id, target_parent_id)
            parent = await self.repository.get_category(target_parent_id)
            if parent is None:
                raise EntityNotFoundError(f"Parent category not found: {target_parent_id}")
            level = parent.level + 1
            if level > 5:
                raise ValidationError("Category hierarchy exceeds maximum depth of 5")

        schema_obj = current.form_schema
        schema_version = current.form_schema_version
        if form_schema is not None:
            schema_obj = FormSchemaDef.from_dict(form_schema)
            schema_version = schema_obj.version

        if metadata is not None:
            reject_executable_payload(metadata, label="category.metadata")

        now = utc_now_iso()
        updated = TicketCategory(
            id=current.id,
            code=current.code,
            name=name if name is not None else current.name,
            parent_id=target_parent_id,
            level=level,
            domain_category=current.domain_category,
            default_priority=default_priority if default_priority is not None else current.default_priority,
            default_severity=default_severity if default_severity is not None else current.default_severity,
            description=description if description is not None else current.description,
            default_queue_id=default_queue_id if default_queue_id is not None else current.default_queue_id,
            default_policy_id=default_policy_id if default_policy_id is not None else current.default_policy_id,
            form_schema=schema_obj,
            form_schema_version=schema_version,
            evidence_required=evidence_required if evidence_required is not None else current.evidence_required,
            is_customer_visible=is_customer_visible if is_customer_visible is not None else current.is_customer_visible,
            is_internal_only=is_internal_only if is_internal_only is not None else current.is_internal_only,
            is_safety_critical=is_safety_critical if is_safety_critical is not None else current.is_safety_critical,
            active=active if active is not None else current.active,
            display_order=display_order if display_order is not None else current.display_order,
            metadata=dict(metadata) if metadata is not None else dict(current.metadata),
            created_at=current.created_at,
            updated_at=now,
        )
        audit = build_audit_entry(
            principal=verified,
            action="CATEGORY_UPDATED",
            entity_type="TICKET_CATEGORY",
            entity_id=current.id,
            correlation_id=corr,
            diff={"parent_id": target_parent_id, "active": updated.active},
        )
        return await self.repository.update_category(updated, audit_entry=audit)

    async def deactivate_category(
        self,
        principal: Optional[SupportPrincipal],
        category_id: str,
        *,
        correlation_id: Optional[str] = None,
    ) -> TicketCategory:
        return await self.update_category(
            principal,
            category_id,
            active=False,
            correlation_id=correlation_id,
        )

    async def delete_category(
        self,
        principal: Optional[SupportPrincipal],
        category_id: str,
    ) -> None:
        """CAT-07: Historical categories referenced by tickets or children cannot be deleted."""
        require_roles(principal, SUPERVISOR_AND_ADMIN_ROLES)
        current = await self.repository.get_category(category_id)
        if current is None:
            raise EntityNotFoundError(f"Category not found: {category_id}")
        ticket_count = await self.repository.count_tickets_for_category(category_id)
        if ticket_count > 0:
            raise PolicyViolationError(
                "CAT-07: Category is referenced by existing tickets; deactivate instead of deleting"
            )
        all_cats = await self.repository.list_categories()
        if any(c.parent_id == category_id for c in all_cats):
            raise PolicyViolationError(
                "Category has child subcategories; deactivate instead of deleting"
            )
        raise PolicyViolationError(
            "CAT-07: Hard deletion of categories is disabled; use deactivation"
        )

    async def list_customer_categories(
        self, principal: Optional[SupportPrincipal]
    ) -> List[TicketCategory]:
        """CAT-05: Customers never see inactive or internal-only categories."""
        verified = require_human_principal(principal)
        if verified.role not in {SupportRole.CUSTOMER, SupportRole.UNVERIFIED_INTAKE}:
            raise AuthorizationDeniedError("Customer category catalog requires customer principal")
        return await self.repository.list_categories(
            active_only=True,
            customer_visible_only=True,
        )

    async def list_admin_categories(
        self,
        principal: Optional[SupportPrincipal],
        *,
        active_only: bool = False,
    ) -> List[TicketCategory]:
        require_roles(principal, INTERNAL_AGENT_ROLES)
        return await self.repository.list_categories(active_only=active_only)

    async def get_category(self, category_id: str) -> Optional[TicketCategory]:
        return await self.repository.get_category(category_id)

    async def validate_ticket_creation(
        self,
        request: TicketCreateRequest,
        *,
        is_customer_actor: bool,
    ) -> Tuple[TicketCategory, Optional[TicketCategory], int]:
        """Enforce CAT-03, CAT-05, and CAT-08 before creating a ticket."""
        cat = await self.repository.get_category(request.category_id)
        if cat is None:
            raise EntityNotFoundError(f"Ticket category not found: {request.category_id}")
        if not cat.active:
            raise ValidationError(f"Inactive category cannot be selected: {cat.code}")
        if is_customer_actor and (cat.is_internal_only or not cat.is_customer_visible):
            raise AuthorizationDeniedError("Internal-only category cannot be selected by customer")

        subcat: Optional[TicketCategory] = None
        if request.subcategory_id is not None:
            subcat = await self.repository.get_category(request.subcategory_id)
            if subcat is None:
                raise EntityNotFoundError(f"Ticket subcategory not found: {request.subcategory_id}")
            if not subcat.active:
                raise ValidationError(f"Inactive subcategory cannot be selected: {subcat.code}")
            if is_customer_actor and (subcat.is_internal_only or not subcat.is_customer_visible):
                raise AuthorizationDeniedError("Internal-only subcategory cannot be selected by customer")
            if subcat.parent_id != cat.id:
                raise ValidationError("Subcategory does not belong to selected parent category")

        target_cat = subcat or cat
        if target_cat.domain_category != request.domain_category:
            raise ValidationError(
                f"domain_category '{request.domain_category.value}' does not match category domain '{target_cat.domain_category.value}'"
            )

        schema = target_cat.form_schema or cat.form_schema
        schema_version = target_cat.form_schema_version if target_cat.form_schema else cat.form_schema_version
        if schema is not None:
            self._validate_form_submission(schema, request, evidence_required=target_cat.evidence_required or cat.evidence_required)
        elif target_cat.evidence_required or cat.evidence_required:
            ev_refs = request.metadata.get("evidence_refs", [])
            if not isinstance(ev_refs, list) or not ev_refs:
                raise ValidationError("Category requires supporting evidence_refs")

        return cat, subcat, schema_version

    async def _assert_no_parent_cycle(self, category_id: str, candidate_parent_id: str) -> None:
        visited = {category_id}
        cursor: Optional[str] = candidate_parent_id
        while cursor is not None:
            if cursor in visited:
                raise ValidationError("CAT-01: Circular category parent-child hierarchy rejected")
            visited.add(cursor)
            node = await self.repository.get_category(cursor)
            if node is None:
                break
            cursor = node.parent_id

    def _validate_form_submission(
        self,
        schema: FormSchemaDef,
        request: TicketCreateRequest,
        *,
        evidence_required: bool,
    ) -> None:
        form_values = request.metadata.get("form_data", {})
        if not isinstance(form_values, dict):
            raise ValidationError("metadata.form_data must be an object")

        if schema.allowed_entity_types:
            linked_types = {link.entity_type for link in request.entity_links}
            disallowed = linked_types - set(schema.allowed_entity_types)
            if disallowed:
                raise ValidationError(
                    f"Entity types not permitted for category form: {sorted(e.value for e in disallowed)}"
                )
            if EntityType.GENERAL not in schema.allowed_entity_types and not request.entity_links:
                raise ValidationError(
                    "Category form requires at least one permitted entity link"
                )

        eval_ctx: Dict[str, Any] = dict(form_values)
        eval_ctx["linked_entity_types"] = [e.entity_type.value for e in request.entity_links]
        eval_ctx["domain_category"] = request.domain_category.value
        eval_ctx["priority"] = request.priority.value
        eval_ctx["severity"] = request.severity.value

        for field_def in schema.fields:
            visible = True
            if field_def.visible_when is not None:
                visible = evaluate_declarative_condition(field_def.visible_when, eval_ctx)
            if not visible:
                continue

            is_required = field_def.required
            if field_def.required_when is not None:
                if evaluate_declarative_condition(field_def.required_when, eval_ctx):
                    is_required = True

            val = form_values.get(field_def.name)
            missing = val is None or val == "" or val == []
            if missing and field_def.field_type == FormFieldType.ORDER_SELECT:
                if any(l.entity_type == EntityType.ORDER for l in request.entity_links):
                    missing = False
            elif missing and field_def.field_type == FormFieldType.ORDER_LINE_SELECT:
                if any(l.entity_type == EntityType.ORDER_LINE or l.line_id is not None for l in request.entity_links):
                    missing = False
            elif missing and field_def.field_type == FormFieldType.SHIPMENT_SELECT:
                if any(l.entity_type == EntityType.SHIPMENT for l in request.entity_links):
                    missing = False
            if is_required and missing:
                raise ValidationError(f"Required category form field missing: {field_def.name}")
            if not missing:
                self._validate_field_value(field_def, val, request)

        need_evidence = evidence_required or schema.evidence_required
        min_ev = max(schema.min_evidence_count, 1 if need_evidence else 0)
        if min_ev > 0:
            ev_refs = request.metadata.get("evidence_refs", [])
            if not isinstance(ev_refs, list) or len(ev_refs) < min_ev:
                raise ValidationError(
                    f"Category requires at least {min_ev} evidence reference(s)"
                )

    @staticmethod
    def _validate_field_value(
        field_def: FormFieldDef,
        val: Any,
        request: TicketCreateRequest,
    ) -> None:
        ft = field_def.field_type
        if ft in (FormFieldType.TEXT, FormFieldType.LONG_TEXT, FormFieldType.DATE, FormFieldType.PAYMENT_REF):
            if not isinstance(val, str):
                raise ValidationError(f"Field '{field_def.name}' must be a string")
            if field_def.min_length is not None and len(val) < field_def.min_length:
                raise ValidationError(f"Field '{field_def.name}' shorter than min_length")
            if field_def.max_length is not None and len(val) > field_def.max_length:
                raise ValidationError(f"Field '{field_def.name}' exceeds max_length")
        elif ft == FormFieldType.NUMBER:
            if isinstance(val, bool) or not isinstance(val, (int, float)):
                raise ValidationError(f"Field '{field_def.name}' must be numeric")
            if field_def.min_value is not None and float(val) < field_def.min_value:
                raise ValidationError(f"Field '{field_def.name}' below min_value")
            if field_def.max_value is not None and float(val) > field_def.max_value:
                raise ValidationError(f"Field '{field_def.name}' exceeds max_value")
        elif ft == FormFieldType.BOOLEAN:
            if not isinstance(val, bool):
                raise ValidationError(f"Field '{field_def.name}' must be boolean")
        elif ft == FormFieldType.SINGLE_SELECT:
            if not isinstance(val, str) or val not in field_def.options:
                raise ValidationError(f"Field '{field_def.name}' invalid option")
        elif ft == FormFieldType.MULTI_SELECT:
            if not isinstance(val, list) or any(v not in field_def.options for v in val):
                raise ValidationError(f"Field '{field_def.name}' invalid multi-select options")
        elif ft == FormFieldType.ORDER_SELECT:
            if not any(l.entity_type == EntityType.ORDER for l in request.entity_links):
                raise ValidationError(f"Field '{field_def.name}' requires an ORDER entity link")
        elif ft == FormFieldType.ORDER_LINE_SELECT:
            if not any(
                l.entity_type == EntityType.ORDER_LINE or l.line_id is not None
                for l in request.entity_links
            ):
                raise ValidationError(f"Field '{field_def.name}' requires an ORDER_LINE entity link or line_id")
        elif ft == FormFieldType.SHIPMENT_SELECT:
            if not any(l.entity_type == EntityType.SHIPMENT for l in request.entity_links):
                raise ValidationError(f"Field '{field_def.name}' requires a SHIPMENT entity link")


def seed_reference_categories_for_tests(
    service: CategoryService,
) -> List[Dict[str, Any]]:
    """Test-only helper returning non-brand-specific reference category payloads across all domains."""
    return [
        {
            "code": "ORDER_ISSUE",
            "name": "Order Issue",
            "domain_category": DomainCategory.COMMERCE,
            "default_priority": Priority.P2,
            "default_severity": Severity.MEDIUM,
        },
        {
            "code": "DELIVERY_STATUS",
            "name": "Delivery & Shipment Enquiry",
            "domain_category": DomainCategory.DELIVERY,
            "default_priority": Priority.P2,
            "default_severity": Severity.MEDIUM,
            "form_schema": {
                "schema_id": "frm_delivery_status",
                "version": 1,
                "allowed_entity_types": ["ORDER", "SHIPMENT"],
                "fields": [
                    {
                        "name": "tracking_issue",
                        "label": "Tracking Status",
                        "field_type": "SINGLE_SELECT",
                        "required": True,
                        "options": ["DELAYED", "STUCK_IN_TRANSIT", "NOT_RECEIVED"],
                    }
                ],
            },
        },
        {
            "code": "PRODUCT_DAMAGED",
            "name": "Damaged Product",
            "domain_category": DomainCategory.COMMERCE,
            "default_priority": Priority.P1,
            "default_severity": Severity.HIGH,
            "evidence_required": True,
            "form_schema": {
                "schema_id": "frm_damaged_product",
                "version": 1,
                "evidence_required": True,
                "min_evidence_count": 1,
                "allowed_entity_types": ["ORDER", "ORDER_LINE"],
                "fields": [
                    {
                        "name": "damage_type",
                        "label": "Damage Type",
                        "field_type": "SINGLE_SELECT",
                        "required": True,
                        "options": ["CRUSHED", "BROKEN_SEAL", "WRONG_ITEM"],
                    },
                    {
                        "name": "affected_line",
                        "label": "Affected Line",
                        "field_type": "ORDER_LINE_SELECT",
                        "required": True,
                    },
                ],
            },
        },
        {
            "code": "PAYMENT_FAILURE",
            "name": "Payment Issue",
            "domain_category": DomainCategory.PAYMENTS,
            "default_priority": Priority.P1,
            "default_severity": Severity.HIGH,
        },
        {
            "code": "REFUND_ENQUIRY",
            "name": "Refund Enquiry",
            "domain_category": DomainCategory.PAYMENTS,
            "default_priority": Priority.P2,
            "default_severity": Severity.MEDIUM,
        },
        {
            "code": "CANCELLATION_REQUEST",
            "name": "Order Cancellation Request",
            "domain_category": DomainCategory.COMMERCE,
            "default_priority": Priority.P1,
            "default_severity": Severity.HIGH,
        },
        {
            "code": "REWARDS_POINTS",
            "name": "Rewards & Wallet Points",
            "domain_category": DomainCategory.REWARDS,
            "default_priority": Priority.P3,
            "default_severity": Severity.LOW,
        },
        {
            "code": "CHALLENGE_PROGRESS",
            "name": "Wellness Challenge Issue",
            "domain_category": DomainCategory.CHALLENGES,
            "default_priority": Priority.P3,
            "default_severity": Severity.LOW,
        },
        {
            "code": "DIAGNOSTIC_BOOKING",
            "name": "Diagnostics Booking Support",
            "domain_category": DomainCategory.DIAGNOSTICS,
            "default_priority": Priority.P1,
            "default_severity": Severity.HIGH,
        },
        {
            "code": "DEVICE_SYNC",
            "name": "Smart Device Connectivity",
            "domain_category": DomainCategory.DEVICES,
            "default_priority": Priority.P2,
            "default_severity": Severity.MEDIUM,
        },
        {
            "code": "ACCOUNT_ACCESS",
            "name": "Account & Profile Issue",
            "domain_category": DomainCategory.ACCOUNT,
            "default_priority": Priority.P2,
            "default_severity": Severity.MEDIUM,
        },
        {
            "code": "FOOD_SAFETY_ALERT",
            "name": "Food Safety & Compliance",
            "domain_category": DomainCategory.FOOD_SAFETY,
            "default_priority": Priority.P0,
            "default_severity": Severity.CRITICAL,
            "is_safety_critical": True,
        },
        {
            "code": "GENERAL_ENQUIRY",
            "name": "General Enquiry",
            "domain_category": DomainCategory.GENERAL,
            "default_priority": Priority.P3,
            "default_severity": Severity.LOW,
        },
    ]

from fastapi import HTTPException
from database import service_client
from repositories.community_compat import community_table

def verify_tribe_access(tribe_id: str, requester_id: str, allowed_roles: list) -> str:
    """
    Verifies if the requester has one of the allowed roles in the given tribe.
    Returns the role if authorized, otherwise raises 403.
    """
    try:
        res = community_table("tribe_members") \
            .select("role") \
            .match({"tribe_id": tribe_id, "user_id": requester_id}) \
            .execute()
        
        if not res.data:
            raise HTTPException(status_code=403, detail="Permission Denied: User is not a member of this tribe")
            
        role = res.data[0].get("role")
        if role not in allowed_roles:
            raise HTTPException(status_code=403, detail=f"Permission Denied: Requires one of {allowed_roles}")
            
        return role
    except HTTPException:
        raise
    except Exception as e:
        print(f"Error in verify_tribe_access: {e}")
        # If the table doesn't exist yet or other DB error, we might log it
        # For security, default to deny if we can't verify
        raise HTTPException(status_code=403, detail="Permission Denied: Could not verify access")

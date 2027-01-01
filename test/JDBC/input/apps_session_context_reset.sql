-- SESSION_CONTEXT and CONTEXT_INFO of the previous user must not survive sp_reset_connection
-- (a pooled connection is reused with it); read-only keys included.
EXEC sp_set_session_context N'apps_tenant', N'acme', 1
GO
EXEC sp_set_session_context N'apps_user', N'alice'
GO
SET CONTEXT_INFO 0x1234ABCD
GO
SELECT CAST(SESSION_CONTEXT(N'apps_tenant') AS nvarchar(20)), CAST(SESSION_CONTEXT(N'apps_user') AS nvarchar(20)), CAST(CONTEXT_INFO() AS varbinary(4))
GO
EXEC sys.sp_reset_connection
GO
SELECT CAST(SESSION_CONTEXT(N'apps_tenant') AS nvarchar(20)), CAST(SESSION_CONTEXT(N'apps_user') AS nvarchar(20)), CAST(CONTEXT_INFO() AS varbinary(4))
GO
-- the read-only key can be set again by the next user
EXEC sp_set_session_context N'apps_tenant', N'globex', 1
GO
SELECT CAST(SESSION_CONTEXT(N'apps_tenant') AS nvarchar(20))
GO
EXEC sys.sp_reset_connection
GO
SELECT CAST(SESSION_CONTEXT(N'apps_tenant') AS nvarchar(20))
GO

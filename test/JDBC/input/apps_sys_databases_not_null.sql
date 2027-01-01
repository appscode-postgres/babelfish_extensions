-- columns SQL Server never returns as NULL (Keycloak reads delayed_durability_desc)
SELECT COUNT(*) FROM sys.databases WHERE delayed_durability_desc IS NULL
GO
SELECT DISTINCT delayed_durability, delayed_durability_desc FROM sys.databases
GO
SELECT COUNT(*) FROM sys.databases WHERE service_broker_guid IS NULL
GO
SELECT COUNT(DISTINCT service_broker_guid) - COUNT(*) FROM sys.databases
GO

-- the function for the wait types of all views
SELECT sys.babelfish_wait_type('Lock', 'transactionid'), sys.babelfish_wait_type('Timeout', 'PgSleep'),
  sys.babelfish_wait_type('IO', 'DataFileRead'), sys.babelfish_wait_type('IO', 'WalSync'),
  sys.babelfish_wait_type('Client', 'ClientWrite')
GO
-- not waiting, and a wait that the function does not know
SELECT sys.babelfish_wait_type(NULL, NULL), sys.babelfish_wait_type('New', 'Event')
GO
-- every wait of PostgreSQL has a name
SELECT type, name FROM pg_catalog.pg_wait_events WHERE sys.babelfish_wait_type(type, name) IS NULL
GO
SELECT CAST(SQL_VARIANT_PROPERTY(CAST(sys.babelfish_wait_type('Timeout', 'PgSleep') AS sql_variant), 'BaseType') AS varchar(20))
GO

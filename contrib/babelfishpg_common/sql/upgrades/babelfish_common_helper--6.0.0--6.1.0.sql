------------------------------------------------------------------------------
---- Include changes related to other datatypes except spatial types here ----
------------------------------------------------------------------------------

-- complain if script is sourced in psql, rather than via ALTER EXTENSION
\echo Use "ALTER EXTENSION ""babelfishpg_common"" UPDATE TO '6.1.0'" to load this file. \quit

-- strings are checked to be well-formed when cast to xml
DROP CAST IF EXISTS (sys.VARCHAR as pg_catalog.xml);
CREATE OR REPLACE FUNCTION sys.varchar2xml(sys.VARCHAR)
RETURNS pg_catalog.xml
AS 'babelfishpg_common', 'varchar2xml'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;
CREATE CAST (sys.VARCHAR as pg_catalog.xml)
WITH FUNCTION sys.varchar2xml(sys.VARCHAR) AS IMPLICIT;
DROP CAST IF EXISTS (sys.BPCHAR as pg_catalog.xml);
CREATE OR REPLACE FUNCTION sys.bpchar2xml(sys.BPCHAR)
RETURNS pg_catalog.xml
AS 'babelfishpg_common', 'varchar2xml'
LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;
CREATE CAST (sys.BPCHAR as pg_catalog.xml)
WITH FUNCTION sys.bpchar2xml(sys.BPCHAR) AS IMPLICIT;

-- complain if script is sourced in psql, rather than via ALTER EXTENSION
\echo Use "ALTER EXTENSION ""babelfishpg_tsql"" UPDATE TO '6.1.0'" to load this file. \quit
-- add 'sys' to search path for the convenience
SELECT set_config('search_path', 'sys, '||current_setting('search_path'), false);

CREATE OR REPLACE PROCEDURE babelfish_drop_deprecated_object(object_type varchar, schema_name varchar, object_name varchar, arg_types varchar DEFAULT '') AS
$$
DECLARE
    error_msg text;
    query1 text;
    query2 text;
    full_object_name text;
BEGIN
    -- Construct full object name with argument types if provided (for aggregates)
    IF arg_types <> '' THEN
        full_object_name := pg_catalog.format('%s.%s(%s)', schema_name, object_name, arg_types);
    ELSE
        full_object_name := pg_catalog.format('%s.%s', schema_name, object_name);
    END IF;

    query1 := pg_catalog.format('alter extension babelfishpg_tsql drop %s %s', object_type, full_object_name);
    query2 := pg_catalog.format('drop %s %s', object_type, full_object_name);
    execute query1;
    execute query2;
EXCEPTION
    when object_not_in_prerequisite_state then --if 'alter extension' statement fails
        GET STACKED DIAGNOSTICS error_msg = MESSAGE_TEXT;
        raise warning '%', error_msg;
    when dependent_objects_still_exist then --if 'drop view' statement fails
        GET STACKED DIAGNOSTICS error_msg = MESSAGE_TEXT;
        raise warning '%', error_msg;
    when undefined_function then --if 'Deprecated function does not exist'
        GET STACKED DIAGNOSTICS error_msg = MESSAGE_TEXT;
        raise warning '%', error_msg;
end
$$
LANGUAGE plpgsql;

-- please add your SQL here
/*
 * Note: These SQL statements may get executed multiple times specially when some features get backpatched.
 * So make sure that any SQL statement (DDL/DML) being added here can be executed multiple times without affecting
 * final behaviour.
 */

CREATE OR REPLACE FUNCTION sys.babelfish_update_server_collation_name() RETURNS VOID
LANGUAGE C
AS 'babelfishpg_common', 'babelfish_update_server_collation_name';

DO
LANGUAGE plpgsql
$$
BEGIN
    -- Check if the GUC is empty
    IF current_setting('babelfishpg_tsql.restored_server_collation_name', true) <> '' THEN
        -- Call the function to update the collation
        EXECUTE 'SELECT sys.babelfish_update_server_collation_name()';
    END IF;
END;
$$;

DO $$
DECLARE
    exception_message text;
BEGIN
    ALTER FUNCTION sys.datetime2fromparts(NUMERIC, NUMERIC, NUMERIC, NUMERIC, NUMERIC, NUMERIC, NUMERIC, NUMERIC) RENAME TO datetime2fromparts_deprecated_in_6_1_0;
EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS
    exception_message = MESSAGE_TEXT;
    RAISE WARNING '%', exception_message;
END;
$$;

CALL sys.babelfish_drop_deprecated_object('function', 'sys', 'datetime2fromparts_deprecated_in_6_1_0');

CREATE OR REPLACE FUNCTION sys.datetime2fromparts(IN p_year INT,
                                                                IN p_month INT,
                                                                IN p_day INT,
                                                                IN p_hour INT,
                                                                IN p_minute INT,
                                                                IN p_seconds INT,
                                                                IN p_fractions INT,
                                                                IN p_precision INT)
RETURNS sys.DATETIME2
AS
$BODY$
DECLARE
   v_fractions VARCHAR;
   v_precision SMALLINT;
   v_err_message VARCHAR;
   v_calc_seconds NUMERIC;
   v_resdatetime TIMESTAMP WITHOUT TIME ZONE;
   v_string pg_catalog.text;
BEGIN
   IF p_precision IS NULL THEN
      RAISE invalid_parameter_value USING 
         MESSAGE := 'Precision argument cannot be null.',
         DETAIL := 'The precision parameter is mandatory for DATETIME2.',
         HINT := 'Provide a valid precision value between 0 and 7.';
   END IF;

   IF p_year IS NULL OR p_month IS NULL OR p_day IS NULL OR 
      p_hour IS NULL OR p_minute IS NULL OR p_seconds IS NULL OR 
      p_fractions IS NULL THEN
      RETURN NULL;
   END IF;

   v_fractions := p_fractions::VARCHAR;
   v_precision := p_precision::SMALLINT;

   IF (scale(p_precision) > 0) THEN
      RAISE most_specific_type_mismatch;
   ELSIF ((p_year NOT BETWEEN 1 AND 9999) OR
       (p_month NOT BETWEEN 1 AND 12) OR
       (p_day NOT BETWEEN 1 AND 31) OR
       (p_hour NOT BETWEEN 0 AND 23) OR
       (p_minute NOT BETWEEN 0 AND 59) OR
       (p_seconds NOT BETWEEN 0 AND 59) OR
       (p_fractions NOT BETWEEN 0 AND 9999999) OR
       (p_fractions != 0 AND char_length(v_fractions) > v_precision))
   THEN
      RAISE invalid_datetime_format;
   ELSIF (v_precision NOT BETWEEN 0 AND 7) THEN
      RAISE invalid_parameter_value;
   END IF;

   v_calc_seconds := pg_catalog.format('%s.%s',
                            p_seconds,
                            substring(rpad(lpad(v_fractions, v_precision, '0'), 7, '0'), 1, v_precision))::NUMERIC;

   v_resdatetime := make_timestamp(p_year,
                         p_month,
                         p_day,
                         p_hour,
                         p_minute,
                         v_calc_seconds);

   v_string := v_resdatetime::pg_catalog.text;

   RETURN CAST(v_string AS sys.DATETIME2);
EXCEPTION
   WHEN most_specific_type_mismatch THEN
      RAISE USING MESSAGE := 'Scale argument is not valid. Valid expressions for data type DATETIME2 scale argument are integer constants and integer constant expressions.',
                  DETAIL := 'Use of incorrect "precision" parameter value during conversion process.',
                  HINT := 'Change "precision" parameter to the proper value and try again.';

   WHEN invalid_parameter_value THEN
      RAISE USING MESSAGE := pg_catalog.format('Specified scale %s is invalid.', v_precision),
                  DETAIL := 'Use of incorrect "precision" parameter value during conversion process.',
                  HINT := 'Change "precision" parameter to the proper value and try again.';

   WHEN invalid_datetime_format THEN
      RAISE USING MESSAGE := 'Cannot construct data type DATETIME2, some of the arguments have values which are not valid.',
                  DETAIL := 'Possible use of incorrect value of date or time part (which lies outside of valid range).',
                  HINT := 'Check each input argument belongs to the valid range and try again.';

   WHEN numeric_value_out_of_range THEN
      GET STACKED DIAGNOSTICS v_err_message = MESSAGE_TEXT;
      v_err_message := pg_catalog.upper(split_part(v_err_message, ' ', 1));

      RAISE USING MESSAGE := pg_catalog.format('Error while trying to cast to %s data type.', v_err_message),
                  DETAIL := pg_catalog.format('Source value is out of %s data type range.', v_err_message),
                  HINT := pg_catalog.format('Correct the source value you are trying to cast to %s data type and try again.',
                                 v_err_message);
END;
$BODY$
LANGUAGE plpgsql
IMMUTABLE;

DO $$
DECLARE
    exception_message text;
BEGIN
    ALTER FUNCTION sys.datetime2fromparts(TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT) RENAME TO datetime2fromparts_text_deprecated_in_6_1_0;
EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS
    exception_message = MESSAGE_TEXT;
    RAISE WARNING '%', exception_message;
END;
$$;

CALL sys.babelfish_drop_deprecated_object('function', 'sys', 'datetime2fromparts_text_deprecated_in_6_1_0');

CREATE OR REPLACE FUNCTION sys.datetime2fromparts(IN p_year TEXT,
                                                                IN p_month TEXT,
                                                                IN p_day TEXT,
                                                                IN p_hour TEXT,
                                                                IN p_minute TEXT,
                                                                IN p_seconds TEXT,
                                                                IN p_fractions TEXT,
                                                                IN p_precision TEXT)
RETURNS sys.DATETIME2
AS
$BODY$
DECLARE
    v_err_message VARCHAR;
BEGIN
    IF p_precision IS NULL THEN
        RAISE invalid_parameter_value USING 
            MESSAGE := 'Precision argument cannot be null.',
            DETAIL := 'The precision parameter is mandatory for DATETIME2.',
            HINT := 'Provide a valid precision value between 0 and 7.';
    END IF;

    IF p_year IS NULL OR p_month IS NULL OR p_day IS NULL OR 
       p_hour IS NULL OR p_minute IS NULL OR p_seconds IS NULL OR 
       p_fractions IS NULL THEN
        RETURN NULL;
    END IF;

    RETURN sys.datetime2fromparts(p_year::INT, p_month::INT, p_day::INT,
                                                p_hour::INT, p_minute::INT, p_seconds::INT,
                                                p_fractions::INT, p_precision::INT);
EXCEPTION
    WHEN invalid_text_representation THEN
        GET STACKED DIAGNOSTICS v_err_message = MESSAGE_TEXT;
        v_err_message := substring(pg_catalog.lower(v_err_message), 'numeric\:\s\"(.*)\"');

        RAISE USING MESSAGE := pg_catalog.format('Error while trying to convert "%s" value to NUMERIC data type.', v_err_message),
                    DETAIL := 'Supplied string value contains illegal characters.',
                    HINT := 'Correct supplied value, remove all illegal characters and try again.';
END;
$BODY$
LANGUAGE plpgsql
IMMUTABLE;

DROP FUNCTION sys.babelfish_update_server_collation_name();

-- reset babelfishpg_tsql.restored_server_collation_name GUC
do
language plpgsql
$$
    declare
        query text;
    begin
        query := pg_catalog.format('alter database %s reset babelfishpg_tsql.restored_server_collation_name', CURRENT_DATABASE());
        execute query;
    end;
$$;

-- Please add your SQLs here

-- Deprecate and drop old aggregates first (they depend on the function)

-- Deprecate and drop old aggregate (6 args) - tsql_select_for_xml_agg
DO $$
DECLARE
    exception_message text;
BEGIN
    ALTER AGGREGATE sys.tsql_select_for_xml_agg(anyelement, integer, text, boolean, text)
    RENAME TO tsql_select_for_xml_agg_deprecated_in_6_1_0;
EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS
    exception_message = MESSAGE_TEXT;
    RAISE WARNING '%', exception_message;
END;
$$;

CALL sys.babelfish_drop_deprecated_object('aggregate', 'sys', 'tsql_select_for_xml_agg_deprecated_in_6_1_0', 'anyelement, integer, text, boolean, text');
-- Deprecate and drop old aggregate (6 args) - tsql_select_for_xml_text_agg
DO $$
DECLARE
    exception_message text;
BEGIN
    ALTER AGGREGATE sys.tsql_select_for_xml_text_agg(anyelement, integer, text, boolean, text)
    RENAME TO tsql_select_for_xml_text_agg_deprecated_in_6_1_0;
EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS
    exception_message = MESSAGE_TEXT;
    RAISE WARNING '%', exception_message;
END;
$$;

CALL sys.babelfish_drop_deprecated_object('aggregate', 'sys', 'tsql_select_for_xml_text_agg_deprecated_in_6_1_0', 'anyelement, integer, text, boolean, text');
-- Deprecate and drop old function (6 args) - after aggregates are gone
DO $$
DECLARE
    exception_message text;
BEGIN
    ALTER FUNCTION sys.tsql_query_to_xml_sfunc(internal, anyelement, integer, text, boolean, text)
    RENAME TO tsql_query_to_xml_sfunc_deprecated_in_6_1_0;
EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS
    exception_message = MESSAGE_TEXT;
    RAISE WARNING '%', exception_message;
END;
$$;
CALL sys.babelfish_drop_deprecated_object('function', 'sys', 'tsql_query_to_xml_sfunc_deprecated_in_6_1_0');

-- Create new function with ELEMENTS parameters (8 args)
CREATE OR REPLACE FUNCTION sys.tsql_query_to_xml_sfunc(
    state INTERNAL,
    rec ANYELEMENT,
    mode int,
    element_name text,
    binary_base64 boolean,
    root_name text,
    elements boolean,
    xsinil boolean
) RETURNS INTERNAL
AS 'babelfishpg_tsql', 'tsql_query_to_xml_sfunc'
LANGUAGE C STABLE;

-- Create new aggregate with ELEMENTS parameters (8 args)
CREATE OR REPLACE AGGREGATE sys.tsql_select_for_xml_agg(
    rec ANYELEMENT,
    mode int,
    element_name text,
    binary_base64 boolean,
    root_name text,
    elements boolean,
    xsinil boolean)
(
    STYPE = INTERNAL,
    SFUNC = tsql_query_to_xml_sfunc,
    FINALFUNC = tsql_query_to_xml_ffunc
);

-- Create new aggregate with ELEMENTS parameters (8 args)
CREATE OR REPLACE AGGREGATE sys.tsql_select_for_xml_text_agg(
    rec ANYELEMENT,
    mode int,
    element_name text,
    binary_base64 boolean,
    root_name text,
    elements boolean,
    xsinil boolean)
(
    STYPE = INTERNAL,
    SFUNC = tsql_query_to_xml_sfunc,
    FINALFUNC = tsql_query_to_xml_text_ffunc
);
/*
 * Note: These SQL statements may get executed multiple times specially when some features get backpatched.
 * So make sure that any SQL statement (DDL/DML) being added here can be executed multiple times without affecting
 * final behaviour.
 */

 DO $$
DECLARE
    exception_message text;
BEGIN
    ALTER FUNCTION sys.fn_varbintohexsubstring(set_prefix INT, expression sys.varbinary(128), start_offset INT, length_to_return INT) RENAME TO fn_varbintohexsubstring_deprecated_in_6_1_0;
EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS
    exception_message = MESSAGE_TEXT;
    RAISE WARNING '%', exception_message;
END;
$$;

CALL sys.babelfish_drop_deprecated_object('function', 'sys', 'fn_varbintohexsubstring_deprecated_in_6_1_0');

-- Add sys.textsize() function for @@textsize support
CREATE OR REPLACE FUNCTION sys.textsize()
RETURNS integer
LANGUAGE plpgsql
STABLE STRICT
AS $$
declare return_value integer;
begin
    return_value := current_setting('babelfishpg_tsql.textsize');
    RETURN return_value;
EXCEPTION
    WHEN others THEN
        RETURN NULL;
END;
$$;
GRANT EXECUTE ON FUNCTION sys.textsize() TO PUBLIC;

create or replace view sys.all_objects as
WITH tt_internal AS MATERIALIZED (
  SELECT typrelid FROM sys.table_types_internal
)
select 
    name collate sys.database_default
  , cast (object_id as integer) 
  , cast ( principal_id as integer)
  , cast (schema_id as integer)
  , cast (parent_object_id as integer)
  , type collate sys.database_default
  , cast (type_desc as sys.nvarchar(60))
  , cast (create_date as sys.datetime)
  , cast (modify_date as sys.datetime)
  , is_ms_shipped
  , cast (is_published as sys.bit)
  , cast (is_schema_published as sys.bit)
from
(
-- Currently for pg_class, pg_proc UNIONs, we separated user defined objects and system objects because the 
-- optimiser will be able to make a better estimation of number of rows(in case the query contains a filter on 
-- is_ms_shipped column) and in turn chooses a better query plan. 

-- details of system tables
select
    t.relname::sys.sysname as name
  , t.oid as object_id
  , null::integer as principal_id
  , s.oid as schema_id
  , 0 as parent_object_id
  , 'U'::char(2) as type
  , 'USER_TABLE' as type_desc
  , null::timestamp as create_date
  , null::timestamp as modify_date
  , 1::sys.bit as is_ms_shipped
  , 0 as is_published
  , 0 as is_schema_published
from pg_class t inner join pg_namespace s on s.oid = t.relnamespace
left join tt_internal tt on t.oid = tt.typrelid
left join sys.babelfish_namespace_ext ext on (s.nspname = ext.nspname and ext.dbid = sys.db_id())
left join sys.shipped_objects_not_in_sys nis on nis.name = t.relname and nis.schemaid = s.oid and nis.type = 'U'
where t.relpersistence in ('p', 'u', 't')
and t.relkind = 'r'
and (s.nspname = 'sys' or (nis.name is not null and ext.nspname is not null))
and tt.typrelid is null
and has_table_privilege(t.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER')
 
union all
-- details of user defined tables
select
    t.relname::sys.sysname as name
  , t.oid as object_id
  , null::integer as principal_id
  , s.oid as schema_id
  , 0 as parent_object_id
  , 'U'::char(2) as type
  , 'USER_TABLE' as type_desc
  , null::timestamp as create_date
  , null::timestamp as modify_date
  , 0::sys.bit as is_ms_shipped
  , 0 as is_published
  , 0 as is_schema_published
from pg_class t inner join pg_namespace s on s.oid = t.relnamespace
left join tt_internal tt on t.oid = tt.typrelid
left join sys.babelfish_namespace_ext ext on (s.nspname = ext.nspname and ext.dbid = sys.db_id())
left join sys.shipped_objects_not_in_sys nis on nis.name = t.relname and nis.schemaid = s.oid and nis.type = 'U'
where t.relpersistence in ('p', 'u', 't')
and (t.relkind = 'r' or t.relkind = 'p')
and t.relispartition = false
and s.nspname <> 'sys' and nis.name is null
and ext.nspname is not null
and tt.typrelid is null
and has_table_privilege(t.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER')
 
union all
-- details of system views
select
    t.relname::sys.sysname as name
  , t.oid as object_id
  , null::integer as principal_id
  , s.oid as schema_id
  , 0 as parent_object_id
  , 'V'::char(2) as type
  , 'VIEW'::varchar(60) as type_desc
  , null::timestamp as create_date
  , null::timestamp as modify_date
  , 1::sys.bit as is_ms_shipped
  , 0 as is_published
  , 0 as is_schema_published
from pg_class t inner join pg_namespace s on s.oid = t.relnamespace
left join sys.babelfish_namespace_ext ext on (s.nspname = ext.nspname and ext.dbid = sys.db_id())
left join sys.shipped_objects_not_in_sys nis on nis.name = t.relname and nis.schemaid = s.oid and nis.type = 'V'
where t.relkind = 'v'
and (s.nspname = 'sys' or (nis.name is not null and ext.nspname is not null))
and has_table_privilege(t.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER')
union all
-- Details of user defined views
select
    t.relname::sys.sysname as name
  , t.oid as object_id
  , null::integer as principal_id
  , s.oid as schema_id
  , 0 as parent_object_id
  , 'V'::char(2) as type
  , 'VIEW'::varchar(60) as type_desc
  , null::timestamp as create_date
  , null::timestamp as modify_date
  , 0::sys.bit as is_ms_shipped
  , 0 as is_published
  , 0 as is_schema_published
from pg_class t inner join pg_namespace s on s.oid = t.relnamespace
left join sys.babelfish_namespace_ext ext on (s.nspname = ext.nspname and ext.dbid = sys.db_id())
left join sys.shipped_objects_not_in_sys nis on nis.name = t.relname and nis.schemaid = s.oid and nis.type = 'V'
where t.relkind = 'v'
and s.nspname <> 'sys' and nis.name is null
and ext.nspname is not null
and has_table_privilege(t.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER')
union all
-- details of user defined and system foreign key constraints
select
    c.conname::sys.sysname as name
  , c.oid as object_id
  , null::integer as principal_id
  , s.oid as schema_id
  , c.conrelid as parent_object_id
  , 'F'::char(2) as type
  , 'FOREIGN_KEY_CONSTRAINT'
  , null::timestamp as create_date
  , null::timestamp as modify_date
  , CAST ((s.nspname = 'sys' or nis.name is not null) as sys.bit ) as is_ms_shipped
  , 0 as is_published
  , 0 as is_schema_published
from pg_constraint c
inner join pg_namespace s on s.oid = c.connamespace
left join sys.babelfish_namespace_ext ext on (s.nspname = ext.nspname and ext.dbid = sys.db_id())
left join sys.shipped_objects_not_in_sys nis on nis.name = c.conname and nis.schemaid = s.oid and nis.type = 'F'
where 
c.contype = 'f'
and (s.nspname = 'sys' or ext.nspname is not null)
union all
-- details of user defined and system primary key constraints
select
    c.conname::sys.sysname as name
  , c.oid as object_id
  , null::integer as principal_id
  , s.oid as schema_id
  , c.conrelid as parent_object_id
  , 'PK'::char(2) as type
  , 'PRIMARY_KEY_CONSTRAINT' as type_desc
  , null::timestamp as create_date
  , null::timestamp as modify_date
  , CAST ((s.nspname = 'sys' or nis.name is not null) as sys.bit) as is_ms_shipped
  , 0 as is_published
  , 0 as is_schema_published
from pg_constraint c
inner join pg_namespace s on s.oid = c.connamespace
left join sys.babelfish_namespace_ext ext on (s.nspname = ext.nspname and ext.dbid = sys.db_id())
left join sys.shipped_objects_not_in_sys nis on nis.name = c.conname and nis.schemaid = s.oid and nis.type = 'PK'
where 
c.contype = 'p'
and (s.nspname = 'sys' or ext.nspname is not null)
union all
-- details of system defined procedures
select
    p.proname::sys.sysname as name 
  , case
    when t.typname = 'trigger' then tr.oid else p.oid
  end as object_id
  , null::integer as principal_id
  , s.oid as schema_id
  , cast (case when tr.tgrelid is not null 
  		       then tr.tgrelid 
  		       else 0 end as int) 
    as parent_object_id
  , case p.prokind
      when 'p' then 'P'::char(2)
      when 'a' then 'AF'::char(2)
      else
        case 
          when t.typname = 'trigger'
            then 'TR'::char(2)
          when p.proretset then
            case 
              when t.typtype = 'c'
                then 'TF'::char(2)
              else 'IF'::char(2)
            end
          else 'FN'::char(2)
        end
    end as type
  , case p.prokind
      when 'p' then 'SQL_STORED_PROCEDURE'::varchar(60)
      when 'a' then 'AGGREGATE_FUNCTION'::varchar(60)
      else
        case 
          when t.typname = 'trigger'
            then 'SQL_TRIGGER'::varchar(60)
          when p.proretset then
            case 
              when t.typtype = 'c'
                then 'SQL_TABLE_VALUED_FUNCTION'::varchar(60)
              else 'SQL_INLINE_TABLE_VALUED_FUNCTION'::varchar(60)
            end
          else 'SQL_SCALAR_FUNCTION'::varchar(60)
        end
    end as type_desc
  , null::timestamp as create_date
  , null::timestamp as modify_date
  , 1::sys.bit as is_ms_shipped
  , 0 as is_published
  , 0 as is_schema_published
from pg_proc p
inner join pg_namespace s on s.oid = p.pronamespace
inner join pg_catalog.pg_type t on t.oid = p.prorettype
left join pg_trigger tr on tr.tgfoid = p.oid
left join sys.babelfish_namespace_ext ext on (s.nspname = ext.nspname and ext.dbid = sys.db_id())
left join sys.shipped_objects_not_in_sys nis on nis.name = p.proname and nis.schemaid = s.oid 
and nis.type = (case p.prokind
      when 'p' then 'P'::char(2)
      when 'a' then 'AF'::char(2)
      else
        case 
          when t.typname = 'trigger'
            then 'TR'::char(2)
          when p.proretset then
            case 
              when t.typtype = 'c'
                then 'TF'::char(2)
              else 'IF'::char(2)
            end
          else 'FN'::char(2)
        end
    end)
where (s.nspname = 'sys' or (nis.name is not null and ext.nspname is not null))
and has_function_privilege(p.oid, 'EXECUTE')
and p.proname != 'pltsql_call_handler'
 
union all
-- details of user defined procedures
select
    p.proname::sys.sysname as name 
  , case
      when t.typname = 'trigger' then tr.oid else p.oid
    end as object_id
  , null::integer as principal_id
  , s.oid as schema_id
  , cast (case when tr.tgrelid is not null 
  		       then tr.tgrelid 
  		       else 0 end as int) 
    as parent_object_id
  , case p.prokind
      when 'p' then 'P'::char(2)
      when 'a' then 'AF'::char(2)
      else
        case 
          when t.typname = 'trigger'
            then 'TR'::char(2)
          when p.proretset then
            case 
              when t.typtype = 'c'
                then 'TF'::char(2)
              else 'IF'::char(2)
            end
          else 'FN'::char(2)
        end
    end as type
  , case p.prokind
      when 'p' then 'SQL_STORED_PROCEDURE'::varchar(60)
      when 'a' then 'AGGREGATE_FUNCTION'::varchar(60)
      else
        case 
          when t.typname = 'trigger'
            then 'SQL_TRIGGER'::varchar(60)
          when p.proretset then
            case 
              when t.typtype = 'c'
                then 'SQL_TABLE_VALUED_FUNCTION'::varchar(60)
              else 'SQL_INLINE_TABLE_VALUED_FUNCTION'::varchar(60)
            end
          else 'SQL_SCALAR_FUNCTION'::varchar(60)
        end
    end as type_desc
  , null::timestamp as create_date
  , null::timestamp as modify_date
  , 0::sys.bit as is_ms_shipped
  , 0 as is_published
  , 0 as is_schema_published
from pg_proc p
inner join pg_namespace s on s.oid = p.pronamespace
inner join pg_catalog.pg_type t on t.oid = p.prorettype
left join pg_trigger tr on tr.tgfoid = p.oid
left join sys.babelfish_namespace_ext ext on (s.nspname = ext.nspname and ext.dbid = sys.db_id())
left join sys.shipped_objects_not_in_sys nis on nis.name = p.proname and nis.schemaid = s.oid 
and nis.type = (case p.prokind
      when 'p' then 'P'::char(2)
      when 'a' then 'AF'::char(2)
      else
        case 
          when t.typname = 'trigger'
            then 'TR'::char(2)
          when p.proretset then
            case 
              when t.typtype = 'c'
                then 'TF'::char(2)
              else 'IF'::char(2)
            end
          else 'FN'::char(2)
        end
    end)
where s.nspname <> 'sys' and nis.name is null
and ext.nspname is not null
and has_function_privilege(p.oid, 'EXECUTE')
 
union all
-- details of all default constraints
select
    ('DF_' || o.relname || '_' || d.oid)::sys.sysname as name
  , d.oid as object_id
  , null::int as principal_id
  , o.relnamespace as schema_id
  , d.adrelid as parent_object_id
  , 'D'::char(2) as type
  , 'DEFAULT_CONSTRAINT'::sys.nvarchar(60) AS type_desc
  , null::timestamp as create_date
  , null::timestamp as modify_date
  , CAST ((s.nspname = 'sys' or nis.name is not null) as sys.bit) as is_ms_shipped
  , 0 as is_published
  , 0 as is_schema_published
from pg_catalog.pg_attrdef d
inner join pg_attribute a on a.attrelid = d.adrelid and d.adnum = a.attnum
inner join pg_class o on d.adrelid = o.oid
inner join pg_namespace s on s.oid = o.relnamespace
left join sys.babelfish_namespace_ext ext on (s.nspname = ext.nspname and ext.dbid = sys.db_id())
left join sys.shipped_objects_not_in_sys nis on nis.name = ('DF_' || o.relname || '_' || d.oid) and nis.schemaid = s.oid and nis.type = 'D'
where a.atthasdef = 't' and a.attgenerated = ''
and (s.nspname = 'sys' or ext.nspname is not null)
and has_column_privilege(a.attrelid, a.attname, 'SELECT,INSERT,UPDATE,REFERENCES')
union all
-- details of all check constraints
select
    c.conname::sys.sysname
  , c.oid::integer as object_id
  , NULL::integer as principal_id 
  , s.oid as schema_id
  , c.conrelid::integer as parent_object_id
  , 'C'::char(2) as type
  , 'CHECK_CONSTRAINT'::sys.nvarchar(60) as type_desc
  , null::sys.datetime as create_date
  , null::sys.datetime as modify_date
  , CAST ((s.nspname = 'sys' or nis.name is not null) as sys.bit) as is_ms_shipped
  , 0 as is_published
  , 0 as is_schema_published
from pg_catalog.pg_constraint as c
inner join pg_namespace s on s.oid = c.connamespace
left join sys.babelfish_namespace_ext ext on (s.nspname = ext.nspname and ext.dbid = sys.db_id())
left join sys.shipped_objects_not_in_sys nis on nis.name = c.conname and nis.schemaid = s.oid and nis.type = 'C'
where 
c.contype = 'c' and c.conrelid != 0
and (s.nspname = 'sys' or ext.nspname is not null)
union all
-- details of user defined and system defined sequence objects
select
  p.relname::sys.sysname as name
  , p.oid as object_id
  , null::integer as principal_id
  , s.oid as schema_id
  , 0 as parent_object_id
  , 'SO'::char(2) as type
  , 'SEQUENCE_OBJECT'::varchar(60) as type_desc
  , null::timestamp as create_date
  , null::timestamp as modify_date
  , CAST ((s.nspname = 'sys' or nis.name is not null) as sys.bit ) as is_ms_shipped
  , 0 as is_published
  , 0 as is_schema_published
from pg_class p
inner join pg_namespace s on s.oid = p.relnamespace
left join sys.babelfish_namespace_ext ext on (s.nspname = ext.nspname and ext.dbid = sys.db_id())
left join sys.shipped_objects_not_in_sys nis on nis.name = p.relname and nis.schemaid = s.oid and nis.type = 'SO'
where p.relkind = 'S'
and (s.nspname = 'sys' or ext.nspname is not null)
union all
-- details of user defined table types
select
    ('TT_' || tt.name || '_' || tt.type_table_object_id)::sys.sysname as name
  , tt.type_table_object_id as object_id
  , tt.principal_id as principal_id
  , tt.schema_id as schema_id
  , 0 as parent_object_id
  , 'TT'::char(2) as type
  , 'TABLE_TYPE'::varchar(60) as type_desc
  , null::timestamp as create_date
  , null::timestamp as modify_date
  , CAST ((tt.schema_id::regnamespace::text = 'sys' or nis.name is not null) as sys.bit ) as is_ms_shipped
  , 0 as is_published
  , 0 as is_schema_published
from sys.table_types tt
left join sys.shipped_objects_not_in_sys nis on nis.name = ('TT_' || tt.name || '_' || tt.type_table_object_id)::name and nis.schemaid = tt.schema_id and nis.type = 'TT'
) ot;
GRANT SELECT ON sys.all_objects TO PUBLIC;

CREATE OR REPLACE VIEW sys.all_sql_modules AS
WITH all_sql_modules_cte AS MATERIALIZED (
SELECT
     CAST(t1.object_id as int)
    ,CAST(t1.definition as sys.nvarchar)
    ,CAST(t1.uses_ansi_nulls as sys.bit)
    ,CAST(t1.uses_quoted_identifier as sys.bit)
    ,CAST(t1.is_schema_bound as sys.bit)
    ,CAST(t1.uses_database_collation as sys.bit)
    ,CAST(t1.is_recompiled as sys.bit)
    ,CAST(t1.null_on_null_input as sys.bit)
    ,CAST(t1.execute_as_principal_id as int)
    ,CAST(t1.uses_native_compilation as sys.bit)
FROM sys.all_sql_modules_internal t1
)
SELECT * FROM all_sql_modules_cte;
GRANT SELECT ON sys.all_sql_modules TO PUBLIC;

CREATE OR REPLACE VIEW sys.system_sql_modules AS
WITH system_sql_modules_cte AS MATERIALIZED ( 
SELECT
     CAST(t1.object_id as int)
    ,CAST(t1.definition as sys.nvarchar)
    ,CAST(t1.uses_ansi_nulls as sys.bit)
    ,CAST(t1.uses_quoted_identifier as sys.bit)
    ,CAST(t1.is_schema_bound as sys.bit)
    ,CAST(t1.uses_database_collation as sys.bit)
    ,CAST(t1.is_recompiled as sys.bit)
    ,CAST(t1.null_on_null_input as sys.bit)
    ,CAST(t1.execute_as_principal_id as int)
    ,CAST(t1.uses_native_compilation as sys.bit)
FROM sys.all_sql_modules_internal t1
WHERE t1.is_ms_shipped = 1
)
SELECT * FROM system_sql_modules_cte;
GRANT SELECT ON sys.system_sql_modules TO PUBLIC;

CREATE OR REPLACE VIEW sys.sql_modules AS
WITH sql_modules_cte AS MATERIALIZED (
SELECT
     CAST(t1.object_id as int)
    ,CAST(t1.definition as sys.nvarchar)
    ,CAST(t1.uses_ansi_nulls as sys.bit)
    ,CAST(t1.uses_quoted_identifier as sys.bit)
    ,CAST(t1.is_schema_bound as sys.bit)
    ,CAST(t1.uses_database_collation as sys.bit)
    ,CAST(t1.is_recompiled as sys.bit)
    ,CAST(t1.null_on_null_input as sys.bit)
    ,CAST(t1.execute_as_principal_id as int)
    ,CAST(t1.uses_native_compilation as sys.bit)
FROM sys.all_sql_modules_internal t1
WHERE t1.is_ms_shipped = 0
)
SELECT * FROM sql_modules_cte;
GRANT SELECT ON sys.sql_modules TO PUBLIC;

-- columnstore index emulation: report index types 5 and 6
create or replace view sys.indexes as
-- Get all indexes from all system and user tables
with index_id_map as MATERIALIZED(
  select
    indexrelid,
    case
      when indisclustered then 1
      else 1+row_number() over(partition by indrelid order by indexrelid)
    end as index_id
  from pg_index
)
select
  cast(X.indrelid as int) as object_id
  , cast(
		coalesce(
			(select pg_catalog.string_agg(
				case
					when option like 'bbf_original_rel_name=%' then substring(option, 23 /* prefix length */)
					else null
				end, ',')
			from unnest(I.reloptions) as option),
			I.relname)
		AS sys.sysname) AS name
  -- emulated columnstore indexes are marked with the bbf_columnstore reloption
  , cast(case
      when 'bbf_columnstore=clustered' = any(I.reloptions) then 5
      when 'bbf_columnstore=nonclustered' = any(I.reloptions) then 6
      when X.indisclustered then 1
      else 2
    end as sys.tinyint) as type
  , cast(case
      when 'bbf_columnstore=clustered' = any(I.reloptions) then 'CLUSTERED COLUMNSTORE'
      when 'bbf_columnstore=nonclustered' = any(I.reloptions) then 'NONCLUSTERED COLUMNSTORE'
      when X.indisclustered then 'CLUSTERED'
      else 'NONCLUSTERED'
    end as sys.nvarchar(60)) as type_desc
  , cast(X.indisunique as sys.bit) as is_unique
  , cast(case when ps.scheme_id is null then 1 else ps.scheme_id end as int) as data_space_id
  , cast(0 as sys.bit) as ignore_dup_key
  , cast(X.indisprimary as sys.bit) as is_primary_key
  , cast(case when const.oid is null then 0 else 1 end as sys.bit) as is_unique_constraint
  , cast(0 as sys.tinyint) as fill_factor
  , cast(case
      when X.indpred is null then 0
      when 'bbf_columnstore=clustered' = any(I.reloptions) then 0
      when 'bbf_columnstore=nonclustered' = any(I.reloptions) then 0
      else 1
    end as sys.bit) as is_padded
  , cast(case when X.indisready then 0 else 1 end as sys.bit) as is_disabled
  , cast(0 as sys.bit) as is_hypothetical
  , cast(1 as sys.bit) as allow_row_locks
  , cast(1 as sys.bit) as allow_page_locks
  , cast(0 as sys.bit) as has_filter
  , cast(null as sys.nvarchar) as filter_definition
  , cast(0 as sys.bit) as auto_created
  , cast(case when 'bbf_columnstore=clustered' = any(I.reloptions) then 1 else imap.index_id end as int) as index_id
from pg_index X 
inner join index_id_map imap on imap.indexrelid = X.indexrelid
inner join pg_class I on I.oid = X.indexrelid
inner join pg_class ptbl on ptbl.oid = X.indrelid and ptbl.relispartition = false
inner join pg_namespace nsp on nsp.oid = I.relnamespace
left join sys.babelfish_namespace_ext ext on (nsp.nspname = ext.nspname and ext.dbid = sys.db_id())
left join sys.babelfish_partition_depend pd on
  (ext.orig_name  = pd.schema_name COLLATE sys.database_default
   and CAST(ptbl.relname AS sys.nvarchar(128)) = pd.table_name COLLATE sys.database_default and pd.dbid = sys.db_id() and ptbl.relkind = 'p')
left join sys.babelfish_partition_scheme ps on (ps.partition_scheme_name = pd.partition_scheme_name and ps.dbid = sys.db_id())
-- check if index is a unique constraint
left join pg_constraint const on const.conindid = I.oid and const.contype = 'u'
where 
-- index is active
X.indislive 
-- filter to get all the objects that belong to sys or babelfish schemas
and (nsp.nspname = 'sys' or ext.nspname is not null)

union all 
-- Create HEAP entries for each system and user table
select
  cast(t.oid as int) as object_id
  , cast(null as sys.sysname) as name
  , cast(0 as sys.tinyint) as type
  , cast('HEAP' as sys.nvarchar(60)) as type_desc
  , cast(0 as sys.bit) as is_unique
  , cast(case when ps.scheme_id is null then 1 else ps.scheme_id end as int) as data_space_id
  , cast(0 as sys.bit) as ignore_dup_key
  , cast(0 as sys.bit) as is_primary_key
  , cast(0 as sys.bit) as is_unique_constraint
  , cast(0 as sys.tinyint) as fill_factor
  , cast(0 as sys.bit) as is_padded
  , cast(0 as sys.bit) as is_disabled
  , cast(0 as sys.bit) as is_hypothetical
  , cast(1 as sys.bit) as allow_row_locks
  , cast(1 as sys.bit) as allow_page_locks
  , cast(0 as sys.bit) as has_filter
  , cast(null as sys.nvarchar) as filter_definition
  , cast(0 as sys.bit) as auto_created
  , cast(0 as int) as index_id
from pg_class t
inner join pg_namespace nsp on nsp.oid = t.relnamespace
left join sys.babelfish_namespace_ext ext on (nsp.nspname = ext.nspname and ext.dbid = sys.db_id())
left join sys.babelfish_partition_depend pd on
  (ext.orig_name = pd.schema_name COLLATE sys.database_default
   and CAST(t.relname AS sys.nvarchar(128)) = pd.table_name COLLATE sys.database_default and pd.dbid = sys.db_id())
left join sys.babelfish_partition_scheme ps on (ps.partition_scheme_name = pd.partition_scheme_name and ps.dbid = sys.db_id())
where (t.relkind = 'r' or t.relkind = 'p')
and t.relispartition = false
-- filter to get all the objects that belong to sys or babelfish schemas
and (nsp.nspname = 'sys' or ext.nspname is not null)
and has_table_privilege(t.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER')
-- a table with a clustered columnstore index is not a heap
and not exists (
  select 1 from pg_index ci
  inner join pg_class cc on cc.oid = ci.indexrelid
  where ci.indrelid = t.oid and 'bbf_columnstore=clustered' = any(cc.reloptions)
)
order by object_id, type_desc;
GRANT SELECT ON sys.indexes TO PUBLIC;

CREATE OR REPLACE FUNCTION sys.INDEXPROPERTY(IN object_id INT, IN index_or_statistics_name sys.nvarchar(128), IN property sys.varchar(128))
RETURNS INT AS
$BODY$
DECLARE
ret_val INT;
BEGIN
	index_or_statistics_name = LOWER(PG_CATALOG.btrim(index_or_statistics_name)) COLLATE sys.database_default;
	property = LOWER(PG_CATALOG.btrim(property)) COLLATE sys.database_default;
    SELECT INTO ret_val
    CASE
       
        WHEN (SELECT CAST(type AS int) FROM sys.indexes i WHERE i.object_id = $1 AND i.name = $2 COLLATE sys.database_default) = 3 -- is XML index
        THEN CAST(NULL AS int)
	    
        WHEN property = 'indexdepth' COLLATE sys.database_default
        THEN CAST(0 AS int)

        WHEN property = 'indexfillfactor' COLLATE sys.database_default
        THEN (SELECT CAST(fill_factor AS int) FROM sys.indexes i WHERE i.object_id = $1 AND i.name = $2 COLLATE sys.database_default)

        WHEN property = 'indexid' COLLATE sys.database_default
        THEN (SELECT CAST(index_id AS int) FROM sys.indexes i WHERE i.object_id = $1 AND i.name = $2 COLLATE sys.database_default)

        WHEN property = 'isautostatistics' COLLATE sys.database_default
        THEN CAST(0 AS int)

        WHEN property = 'isclustered' COLLATE sys.database_default
        THEN (SELECT CAST(CASE WHEN type IN (1, 5) THEN 1 ELSE 0 END AS int) FROM sys.indexes i WHERE i.object_id = $1 AND i.name = $2 COLLATE sys.database_default)
        
        WHEN property = 'isdisabled' COLLATE sys.database_default
        THEN (SELECT CAST(is_disabled AS int) FROM sys.indexes i WHERE i.object_id = $1 AND i.name = $2 COLLATE sys.database_default)
        
        WHEN property = 'isfulltextkey' COLLATE sys.database_default
        THEN CAST(0 AS int)
        
        WHEN property = 'ishypothetical' COLLATE sys.database_default
        THEN (SELECT CAST(is_hypothetical AS int) FROM sys.indexes i WHERE i.object_id = $1 AND i.name = $2 COLLATE sys.database_default)
        
        WHEN property = 'ispadindex' COLLATE sys.database_default
        THEN (SELECT CAST(is_padded AS int) FROM sys.indexes i WHERE i.object_id = $1 AND i.name = $2 COLLATE sys.database_default)
        
        WHEN property = 'ispagelockdisallowed' COLLATE sys.database_default
        THEN (SELECT CAST(CASE WHEN allow_page_locks = 1 THEN 0 ELSE 1 END AS int) FROM sys.indexes i WHERE i.object_id = $1 AND i.name = $2 COLLATE sys.database_default)
        
        WHEN property = 'isrowlockdisallowed' COLLATE sys.database_default
        THEN (SELECT CAST(CASE WHEN allow_row_locks = 1 THEN 0 ELSE 1 END AS int) FROM sys.indexes i WHERE i.object_id=$1 AND i.name = $2 COLLATE sys.database_default)
        
        WHEN property = 'isstatistics' COLLATE sys.database_default
        THEN CAST(0 AS int)
        
        WHEN property = 'isunique' COLLATE sys.database_default
        THEN (SELECT CAST(is_unique AS int) FROM sys.indexes i WHERE i.object_id = $1 AND i.name = $2 COLLATE sys.database_default)
        
        WHEN property = 'iscolumnstore' COLLATE sys.database_default
        THEN (SELECT CAST(CASE WHEN type IN (5, 6) THEN 1 ELSE 0 END AS int) FROM sys.indexes i WHERE i.object_id = $1 AND i.name = $2 COLLATE sys.database_default)
        
        WHEN property = 'isoptimizedforsequentialkey' COLLATE sys.database_default
        THEN CAST(0 AS int)
    ELSE
        CAST(NULL AS int)
    END;
RETURN ret_val;
END;
$BODY$
LANGUAGE plpgsql STABLE;
GRANT EXECUTE ON FUNCTION sys.INDEXPROPERTY(IN object_id INT, IN index_or_statistics_name sys.nvarchar(128),  IN property sys.varchar(128)) TO PUBLIC;

CREATE OR REPLACE VIEW sys.index_columns
AS
WITH index_id_map AS MATERIALIZED (
  SELECT
    indexrelid,
    CASE
      WHEN indisclustered THEN 1
      ELSE 1+row_number() OVER(PARTITION BY indrelid ORDER BY indexrelid)
    END AS index_id
  FROM pg_index
)
SELECT
    CAST(i.indrelid AS INT) AS object_id,
    -- should match index_id of sys.indexes 
    CAST(imap.index_id AS INT) AS index_id,
    CAST(a.index_column_id AS INT) AS index_column_id,
    CAST(a.attnum AS INT) AS column_id,
    CAST(CASE
            WHEN a.index_column_id <= i.indnkeyatts THEN a.index_column_id
            ELSE 0
         END AS SYS.TINYINT) AS key_ordinal,
    CAST(0 AS SYS.TINYINT) AS partition_ordinal,
    CAST(CASE
            WHEN i.indoption[a.index_column_id-1] & 1 = 1 THEN 1
            ELSE 0 
        END AS SYS.BIT) AS is_descending_key,
    CAST((a.index_column_id > i.indnkeyatts) AS SYS.BIT) AS is_included_column
FROM
    pg_index i
    INNER JOIN index_id_map imap ON imap.indexrelid = i.indexrelid
    INNER JOIN pg_class c ON i.indrelid = c.oid and c.relispartition = false
    INNER JOIN pg_namespace nsp ON nsp.oid = c.relnamespace
    LEFT JOIN sys.babelfish_namespace_ext ext ON (nsp.nspname = ext.nspname AND ext.dbid = sys.db_id())
    LEFT JOIN unnest(i.indkey) WITH ORDINALITY AS a(attnum, index_column_id) ON true
WHERE
    has_table_privilege(c.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER') AND
    (nsp.nspname = 'sys' OR ext.nspname is not null) AND
    i.indislive AND
    -- emulated columnstore indexes have no real key columns
    NOT EXISTS (
        SELECT 1 FROM pg_class ic WHERE ic.oid = i.indexrelid AND
        ic.reloptions && ARRAY['bbf_columnstore=clustered', 'bbf_columnstore=nonclustered']
    )
UNION ALL
-- entries for index of partitioned table
SELECT
    CAST(i.indrelid AS INT) AS object_id,
    -- should match index_id of sys.indexes
    CAST(imap.index_id AS INT) AS index_id,
    CAST(ARRAY_LENGTH(i.indkey, 1) + 1 AS INT) AS index_column_id,
    CAST(a.attnum AS INT) AS column_id, 
    CAST(0 AS SYS.TINYINT) AS key_ordinal,
    CAST(a.ordinal_position AS SYS.TINYINT) AS partition_ordinal,
    CAST(0 AS SYS.BIT) AS is_descending_key,
    CAST(0 AS SYS.BIT) AS is_included_column
FROM
    pg_index i
    INNER JOIN index_id_map imap ON imap.indexrelid = i.indexrelid
    INNER JOIN pg_class tbl on tbl.oid = i.indrelid and tbl.relkind = 'p'
    INNER JOIN pg_namespace nsp on tbl.relnamespace = nsp.oid
    INNER JOIN sys.babelfish_namespace_ext ext on (nsp.nspname = ext.nspname and ext.dbid = sys.db_id())
    INNER JOIN pg_partitioned_table ppt ON ppt.partrelid = tbl.oid
    LEFT JOIN unnest(ppt.partattrs) WITH ORDINALITY AS a(attnum, ordinal_position) ON true
WHERE
    has_table_privilege(tbl.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER') AND
    i.indislive AND
    -- emulated columnstore indexes have no real key columns
    NOT EXISTS (
        SELECT 1 FROM pg_class ic WHERE ic.oid = i.indexrelid AND
        ic.reloptions && ARRAY['bbf_columnstore=clustered', 'bbf_columnstore=nonclustered']
    )
UNION ALL
-- Heap entries for partitioned table
SELECT
  CAST(t.oid as int) as object_id,
  -- a table with a clustered columnstore index is not a heap
  CAST(CASE WHEN EXISTS (
    SELECT 1 FROM pg_index ci INNER JOIN pg_class cc ON cc.oid = ci.indexrelid
    WHERE ci.indrelid = t.oid AND 'bbf_columnstore=clustered' = ANY(cc.reloptions)
  ) THEN 1 ELSE 0 END AS INT) AS index_id,
  CAST(a.ordinal_position AS INT) AS index_column_id,
  CAST(a.attnum AS INT) AS column_id,
  CAST(0 AS SYS.TINYINT) AS key_ordinal,
  CAST(a.ordinal_position AS SYS.TINYINT) AS partition_ordinal,
  CAST(0 AS SYS.BIT) AS is_descending_key,
  CAST(0 AS SYS.BIT) AS is_included_column
FROM 
    pg_class t
    INNER JOIN pg_namespace nsp on t.relnamespace = nsp.oid
    INNER JOIN sys.babelfish_namespace_ext ext on (nsp.nspname = ext.nspname and ext.dbid = sys.db_id())
    INNER JOIN pg_partitioned_table ppt ON ppt.partrelid = t.oid
    LEFT JOIN unnest(ppt.partattrs) WITH ORDINALITY AS a(attnum, ordinal_position) ON true
WHERE
    t.relkind = 'p'
    AND has_table_privilege(t.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER');
GRANT SELECT ON sys.index_columns TO PUBLIC;
-- ALTER DATABASE ... SET: report the recorded values
CREATE OR REPLACE VIEW sys.sysdatabases AS
SELECT
t.name,
sys.db_id(t.name) AS dbid,
CAST(CAST(r.oid AS int) AS SYS.VARBINARY(85)) AS sid,
CAST(0 AS SMALLINT) AS mode,
t.status,
t.status2,
CAST(t.crdate AS SYS.DATETIME) AS crdate,
CAST('1900-01-01 00:00:00.000' AS SYS.DATETIME) AS reserved,
CAST(0 AS INT) AS category,
CAST(COALESCE((NULLIF(t.properties, '')::pg_catalog.jsonb ->> 'compatibility_level')::INT, 120) AS SYS.TINYINT) AS cmptlevel,
CAST(NULL AS SYS.NVARCHAR(260)) AS filename,
CAST(NULL AS SMALLINT) AS version
FROM sys.babelfish_sysdatabases AS t
LEFT OUTER JOIN pg_catalog.pg_roles r on r.rolname = t.owner;

GRANT SELECT ON sys.sysdatabases TO PUBLIC;

create or replace view sys.databases as
select
  CAST(d.name as SYS.SYSNAME) as name
  , CAST(sys.db_id(d.name) as INT) as database_id
  , CAST(NULL as INT) as source_database_id
  , cast(s.sid as SYS.VARBINARY(85)) as owner_sid
  , CAST(d.crdate AS SYS.DATETIME) as create_date
  , CAST(s.cmptlevel AS SYS.TINYINT) as compatibility_level
  , CAST(c.collname as SYS.SYSNAME) as collation_name
  , CAST(0 AS SYS.TINYINT)  as user_access
  , CAST('MULTI_USER' AS SYS.NVARCHAR(60)) as user_access_desc
  , CAST(0 AS SYS.BIT) as is_read_only
  , CAST(COALESCE((o.options ->> 'auto_close')::INT, 0) AS SYS.BIT) as is_auto_close_on
  , CAST(COALESCE((o.options ->> 'auto_shrink')::INT, 0) AS SYS.BIT) as is_auto_shrink_on
  , CAST(0 AS SYS.TINYINT) as state
  , CAST('ONLINE' AS SYS.NVARCHAR(60)) as state_desc
  , CAST(
	  	CASE 
			WHEN pg_is_in_recovery() is false THEN 0 
			WHEN pg_is_in_recovery() is true THEN 1 
		END 
	AS SYS.BIT) as is_in_standby
  , CAST(0 AS SYS.BIT) as is_cleanly_shutdown
  , CAST(0 AS SYS.BIT) as is_supplemental_logging_enabled
  , CAST(1 AS SYS.TINYINT) as snapshot_isolation_state
  , CAST('ON' AS SYS.NVARCHAR(60)) as snapshot_isolation_state_desc
  , CAST(1 AS SYS.BIT) as is_read_committed_snapshot_on
  , CAST(COALESCE((o.options ->> 'recovery_model')::INT, 1) AS SYS.TINYINT) as recovery_model
  , CAST(CASE (o.options ->> 'recovery_model')::INT WHEN 2 THEN 'BULK_LOGGED' WHEN 3 THEN 'SIMPLE' ELSE 'FULL' END AS SYS.NVARCHAR(60)) as recovery_model_desc
  , CAST(COALESCE((o.options ->> 'page_verify')::INT, 0) AS SYS.TINYINT) as page_verify_option
  , CAST(CASE (o.options ->> 'page_verify')::INT WHEN 0 THEN 'NONE' WHEN 1 THEN 'TORN_PAGE_DETECTION' WHEN 2 THEN 'CHECKSUM' END AS SYS.NVARCHAR(60)) as page_verify_option_desc
  , CAST(COALESCE((o.options ->> 'auto_create_statistics')::INT, 1) AS SYS.BIT) as is_auto_create_stats_on
  , CAST(0 AS SYS.BIT) as is_auto_create_stats_incremental_on
  , CAST(COALESCE((o.options ->> 'auto_update_statistics')::INT, 0) AS SYS.BIT) as is_auto_update_stats_on
  , CAST(COALESCE((o.options ->> 'auto_update_statistics_async')::INT, 0) AS SYS.BIT) as is_auto_update_stats_async_on
  , CAST(0 AS SYS.BIT) as is_ansi_null_default_on
  , CAST(0 AS SYS.BIT) as is_ansi_nulls_on
  , CAST(0 AS SYS.BIT) as is_ansi_padding_on
  , CAST(0 AS SYS.BIT) as is_ansi_warnings_on
  , CAST(0 AS SYS.BIT) as is_arithabort_on
  , CAST(0 AS SYS.BIT) as is_concat_null_yields_null_on
  , CAST(0 AS SYS.BIT) as is_numeric_roundabort_on
  , CAST(0 AS SYS.BIT) as is_quoted_identifier_on
  , CAST(0 AS SYS.BIT) as is_recursive_triggers_on
  , CAST(0 AS SYS.BIT) as is_cursor_close_on_commit_on
  , CAST(0 AS SYS.BIT) as is_local_cursor_default
  , CAST(0 AS SYS.BIT) as is_fulltext_enabled
  , CAST(0 AS SYS.BIT) as is_trustworthy_on
  , CAST(0 AS SYS.BIT) as is_db_chaining_on
  , CAST(COALESCE((o.options ->> 'parameterization_forced')::INT, 0) AS SYS.BIT) as is_parameterization_forced
  , CAST(0 AS SYS.BIT) as is_master_key_encrypted_by_server
  , CAST(0 AS SYS.BIT) as is_query_store_on
  , CAST(0 AS SYS.BIT) as is_published
  , CAST(0 AS SYS.BIT) as is_subscribed
  , CAST(0 AS SYS.BIT) as is_merge_published
  , CAST(0 AS SYS.BIT) as is_distributor
  , CAST(0 AS SYS.BIT) as is_sync_with_backup
  /* every SQL Server database has a service broker GUID; derive a stable one from the name, as there is no broker */
  , CAST(pg_catalog.md5('service_broker:' || d.name) AS SYS.UNIQUEIDENTIFIER) as service_broker_guid
  , CAST(0 AS SYS.BIT) as is_broker_enabled
  , CAST(0 AS SYS.TINYINT) as log_reuse_wait
  , CAST('NOTHING' AS SYS.NVARCHAR(60)) as log_reuse_wait_desc
  , CAST(0 AS SYS.BIT) as is_date_correlation_on
  , CAST(0 AS SYS.BIT) as is_cdc_enabled
  , CAST(0 AS SYS.BIT) as is_encrypted
  , CAST(0 AS SYS.BIT) as is_honor_broker_priority_on
  , CAST(NULL AS SYS.UNIQUEIDENTIFIER) as replica_id
  , CAST(NULL AS SYS.UNIQUEIDENTIFIER) as group_database_id
  , CAST(NULL AS INT) as resource_pool_id
  , CAST(NULL AS SMALLINT) as default_language_lcid
  , CAST(NULL AS SYS.NVARCHAR(128)) as default_language_name
  , CAST(NULL AS INT) as default_fulltext_language_lcid
  , CAST(NULL AS SYS.NVARCHAR(128)) as default_fulltext_language_name
  , CAST(NULL AS SYS.BIT) as is_nested_triggers_on
  , CAST(NULL AS SYS.BIT) as is_transform_noise_words_on
  , CAST(NULL AS SMALLINT) as two_digit_year_cutoff
  , CAST(0 AS SYS.TINYINT) as containment
  , CAST('NONE' AS SYS.NVARCHAR(60)) as containment_desc
  , CAST(COALESCE((o.options ->> 'target_recovery_time')::INT, 0) AS INT) as target_recovery_time_in_seconds
  , CAST(0 AS INT) as delayed_durability
  , CAST('DISABLED' AS SYS.NVARCHAR(60)) as delayed_durability_desc
  , CAST(0 AS SYS.BIT) as is_memory_optimized_elevate_to_snapshot_on
  , CAST(0 AS SYS.BIT) as is_federation_member
  , CAST(0 AS SYS.BIT) as is_remote_data_archive_enabled
  , CAST(0 AS SYS.BIT) as is_mixed_page_allocation_on
  , CAST(0 AS SYS.BIT) as is_temporal_history_retention_enabled
  , CAST(0 AS INT) as catalog_collation_type
  , CAST('Not Applicable' AS SYS.NVARCHAR(60)) as catalog_collation_type_desc
  , CAST(NULL AS SYS.NVARCHAR(128)) as physical_database_name
  , CAST(0 AS SYS.BIT) as is_result_set_caching_on
  , CAST(0 AS SYS.BIT) as is_accelerated_database_recovery_on
  , CAST(0 AS SYS.BIT) as is_tempdb_spill_to_remote_store
  , CAST(0 AS SYS.BIT) as is_stale_page_detection_on
  , CAST(0 AS SYS.BIT) as is_memory_optimized_enabled
  , CAST(0 AS SYS.BIT) as is_ledger_on
 from sys.babelfish_sysdatabases d 
 INNER JOIN sys.sysdatabases s on d.dbid = s.dbid
 LEFT OUTER JOIN pg_catalog.pg_collation c ON d.default_collation = c.collname
 /* values set by ALTER DATABASE ... SET */
 CROSS JOIN LATERAL (SELECT NULLIF(d.properties, '')::pg_catalog.jsonb AS options) AS o;
GRANT SELECT ON sys.databases TO PUBLIC;

CREATE OR REPLACE FUNCTION sys.databasepropertyex (TEXT, TEXT)
    RETURNS sys.SQL_VARIANT AS 'babelfishpg_tsql', 'databasepropertyex' LANGUAGE C STABLE STRICT PARALLEL SAFE;

-- sp_configure and RECONFIGURE
INSERT INTO sys.babelfish_configurations
SELECT * FROM (VALUES
            (518, CAST('show advanced options' AS sys.nvarchar(35)), CAST(0 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST(1 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST('show advanced options' AS sys.nvarchar(255)), sys.bitin('1'), sys.bitin('0'), CAST('show advanced options' AS sys.nvarchar(255)), CAST('show advanced options' AS sys.nvarchar(255))),
            (1562, CAST('clr enabled' AS sys.nvarchar(35)), CAST(0 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST(1 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST('clr enabled' AS sys.nvarchar(255)), sys.bitin('1'), sys.bitin('0'), CAST('clr enabled' AS sys.nvarchar(255)), CAST('clr enabled' AS sys.nvarchar(255))),
            (1587, CAST('clr strict security' AS sys.nvarchar(35)), CAST(1 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST(1 AS sys.sql_variant), CAST(1 AS sys.sql_variant), CAST('clr strict security' AS sys.nvarchar(255)), sys.bitin('1'), sys.bitin('1'), CAST('clr strict security' AS sys.nvarchar(255)), CAST('clr strict security' AS sys.nvarchar(255))),
            (1539, CAST('max degree of parallelism' AS sys.nvarchar(35)), CAST(0 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST(32767 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST('max degree of parallelism' AS sys.nvarchar(255)), sys.bitin('1'), sys.bitin('1'), CAST('max degree of parallelism' AS sys.nvarchar(255)), CAST('max degree of parallelism' AS sys.nvarchar(255))),
            (1538, CAST('cost threshold for parallelism' AS sys.nvarchar(35)), CAST(5 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST(32767 AS sys.sql_variant), CAST(5 AS sys.sql_variant), CAST('cost threshold for parallelism' AS sys.nvarchar(255)), sys.bitin('1'), sys.bitin('1'), CAST('cost threshold for parallelism' AS sys.nvarchar(255)), CAST('cost threshold for parallelism' AS sys.nvarchar(255))),
            (1544, CAST('max server memory (MB)' AS sys.nvarchar(35)), CAST(2147483647 AS sys.sql_variant), CAST(128 AS sys.sql_variant), CAST(2147483647 AS sys.sql_variant), CAST(2147483647 AS sys.sql_variant), CAST('max server memory (MB)' AS sys.nvarchar(255)), sys.bitin('1'), sys.bitin('1'), CAST('max server memory (MB)' AS sys.nvarchar(255)), CAST('max server memory (MB)' AS sys.nvarchar(255))),
            (1543, CAST('min server memory (MB)' AS sys.nvarchar(35)), CAST(0 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST(2147483647 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST('min server memory (MB)' AS sys.nvarchar(255)), sys.bitin('1'), sys.bitin('1'), CAST('min server memory (MB)' AS sys.nvarchar(255)), CAST('min server memory (MB)' AS sys.nvarchar(255))),
            (1581, CAST('optimize for ad hoc workloads' AS sys.nvarchar(35)), CAST(0 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST(1 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST('optimize for ad hoc workloads' AS sys.nvarchar(255)), sys.bitin('1'), sys.bitin('1'), CAST('optimize for ad hoc workloads' AS sys.nvarchar(255)), CAST('optimize for ad hoc workloads' AS sys.nvarchar(255))),
            (117, CAST('remote access' AS sys.nvarchar(35)), CAST(1 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST(1 AS sys.sql_variant), CAST(1 AS sys.sql_variant), CAST('remote access' AS sys.nvarchar(255)), sys.bitin('0'), sys.bitin('0'), CAST('remote access' AS sys.nvarchar(255)), CAST('remote access' AS sys.nvarchar(255))),
            (1576, CAST('remote admin connections' AS sys.nvarchar(35)), CAST(0 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST(1 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST('remote admin connections' AS sys.nvarchar(255)), sys.bitin('1'), sys.bitin('0'), CAST('remote admin connections' AS sys.nvarchar(255)), CAST('remote admin connections' AS sys.nvarchar(255))),
            (16384, CAST('Agent XPs' AS sys.nvarchar(35)), CAST(0 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST(1 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST('Agent XPs' AS sys.nvarchar(255)), sys.bitin('1'), sys.bitin('1'), CAST('Agent XPs' AS sys.nvarchar(255)), CAST('Agent XPs' AS sys.nvarchar(255))),
            (16388, CAST('Ole Automation Procedures' AS sys.nvarchar(35)), CAST(0 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST(1 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST('Ole Automation Procedures' AS sys.nvarchar(255)), sys.bitin('1'), sys.bitin('1'), CAST('Ole Automation Procedures' AS sys.nvarchar(255)), CAST('Ole Automation Procedures' AS sys.nvarchar(255))),
            (16390, CAST('xp_cmdshell' AS sys.nvarchar(35)), CAST(0 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST(1 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST('xp_cmdshell' AS sys.nvarchar(255)), sys.bitin('1'), sys.bitin('1'), CAST('xp_cmdshell' AS sys.nvarchar(255)), CAST('xp_cmdshell' AS sys.nvarchar(255))),
            (16391, CAST('Ad Hoc Distributed Queries' AS sys.nvarchar(35)), CAST(0 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST(1 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST('Ad Hoc Distributed Queries' AS sys.nvarchar(255)), sys.bitin('1'), sys.bitin('1'), CAST('Ad Hoc Distributed Queries' AS sys.nvarchar(255)), CAST('Ad Hoc Distributed Queries' AS sys.nvarchar(255))),
            (16386, CAST('Database Mail XPs' AS sys.nvarchar(35)), CAST(0 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST(1 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST('Database Mail XPs' AS sys.nvarchar(255)), sys.bitin('1'), sys.bitin('1'), CAST('Database Mail XPs' AS sys.nvarchar(255)), CAST('Database Mail XPs' AS sys.nvarchar(255))),
            (1579, CAST('backup compression default' AS sys.nvarchar(35)), CAST(0 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST(1 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST('backup compression default' AS sys.nvarchar(255)), sys.bitin('1'), sys.bitin('0'), CAST('backup compression default' AS sys.nvarchar(255)), CAST('backup compression default' AS sys.nvarchar(255))),
            (109, CAST('fill factor (%)' AS sys.nvarchar(35)), CAST(0 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST(100 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST('fill factor (%)' AS sys.nvarchar(255)), sys.bitin('0'), sys.bitin('1'), CAST('fill factor (%)' AS sys.nvarchar(255)), CAST('fill factor (%)' AS sys.nvarchar(255))),
            (16393, CAST('contained database authentication' AS sys.nvarchar(35)), CAST(0 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST(1 AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST('contained database authentication' AS sys.nvarchar(255)), sys.bitin('1'), sys.bitin('0'), CAST('contained database authentication' AS sys.nvarchar(255)), CAST('contained database authentication' AS sys.nvarchar(255))),
            (103, CAST('user connections' AS sys.nvarchar(35)), CAST(NULL::INT AS sys.sql_variant), CAST(0 AS sys.sql_variant), CAST(32767 AS sys.sql_variant), CAST(NULL::INT AS sys.sql_variant), CAST('user connections' AS sys.nvarchar(255)), sys.bitin('0'), sys.bitin('1'), CAST('user connections' AS sys.nvarchar(255)), CAST('user connections' AS sys.nvarchar(255)))
    ) AS n(id, name, value, minimum, maximum, value_in_use, description, is_dynamic, is_advanced, c1, c2)
WHERE NOT EXISTS (SELECT 1 FROM sys.babelfish_configurations c WHERE c.configuration_id = n.id);

CREATE OR REPLACE VIEW sys.configurations
AS
SELECT  configuration_id, 
        name,
        value,
        minimum,
        maximum,
        value_in_use,
        description,
        is_dynamic, 
        is_advanced 
FROM sys.babelfish_configurations
WHERE configuration_id <> 103
UNION ALL
SELECT 
CAST(103 as INT) AS configuration_id,
CAST('user connections' AS SYS.NVARCHAR(35)) AS name,
COALESCE((SELECT c.value FROM sys.babelfish_configurations c WHERE c.configuration_id = 103),
         CAST(CAST(s.setting AS INT) AS sys.sql_variant)) AS value,
CAST(CAST(0 AS INT) AS sys.sql_variant) AS minimum,
CAST(CAST(32767 AS INT) AS sys.sql_variant) AS maximum,
CAST(CAST(s.setting AS INT) AS sys.sql_variant) AS value_in_use,
CAST(s.short_desc AS sys.nvarchar(255)) AS description,
CAST(CAST(0 AS sys.BIT) AS sys.BIT) AS is_dynamic,
CAST(CAST(1 AS sys.BIT) AS sys.BIT) AS is_advanced
FROM pg_catalog.pg_settings s where name = 'max_connections'
UNION ALL
SELECT 
CAST(505 as INT) AS configuration_id,
CAST('network packet size (B)' AS SYS.NVARCHAR(35)) AS name,
CAST(CAST(s.setting AS INT) AS sys.sql_variant) AS value,
CAST(CAST(s.min_val AS INT) AS sys.sql_variant) AS minimum,
CAST(CAST(s.max_val AS INT) AS sys.sql_variant) AS maximum,
CAST(CAST(s.setting AS INT) AS sys.sql_variant) AS value_in_use,
CAST(s.short_desc AS sys.nvarchar(255)) AS description,
CAST(CAST(1 AS sys.BIT) AS sys.BIT) AS is_dynamic,
CAST(CAST(1 AS sys.BIT) AS sys.BIT) AS is_advanced
FROM pg_catalog.pg_settings s where name = 'babelfishpg_tds.tds_default_packet_size'
ORDER BY configuration_id;
GRANT SELECT ON sys.configurations TO PUBLIC;

CREATE OR REPLACE FUNCTION sys.babelfish_sp_configure_name(IN "@configname" sys.nvarchar)
RETURNS sys.nvarchar
AS 'babelfishpg_tsql', 'babelfish_sp_configure_name' LANGUAGE C STABLE;

CREATE OR REPLACE FUNCTION sys.babelfish_sp_configure_set(IN "@configname" sys.nvarchar, IN "@configvalue" INT)
RETURNS INT
AS 'babelfishpg_tsql', 'babelfish_sp_configure_set' LANGUAGE C VOLATILE;

CREATE OR REPLACE PROCEDURE sys.sp_configure(IN "@configname" sys.nvarchar(35) DEFAULT NULL,
                                             IN "@configvalue" INT DEFAULT NULL)
LANGUAGE 'pltsql'
AS $$
BEGIN
  DECLARE @name sys.nvarchar(35);
  DECLARE @rc INT;

  IF @configvalue IS NOT NULL
  BEGIN
    SELECT @rc = sys.babelfish_sp_configure_set(@configname, @configvalue);
    RETURN @rc;
  END

  SELECT @name = sys.babelfish_sp_configure_name(@configname);

  SELECT name,
         CAST(minimum AS INT) AS minimum,
         CAST(maximum AS INT) AS maximum,
         CAST(value AS INT) AS config_value,
         CAST(value_in_use AS INT) AS run_value
  FROM sys.configurations
  WHERE name = @name
     OR (@name IS NULL AND (CAST(is_advanced AS INT) = 0
                            OR EXISTS (SELECT 1 FROM sys.configurations
                                       WHERE configuration_id = 518 AND CAST(value_in_use AS INT) = 1)))
  ORDER BY name;

  RETURN 0;
END;
$$;
GRANT EXECUTE ON PROCEDURE sys.sp_configure(IN sys.nvarchar, IN INT) TO PUBLIC;

/* The ctids that the lock step of the statement locked: see bbf_locked_tids in pltsql_utils.c */
CREATE OR REPLACE FUNCTION sys.bbf_locked_tids()
RETURNS tid[]
AS 'babelfishpg_tsql', 'bbf_locked_tids' LANGUAGE C STABLE PARALLEL UNSAFE;

CREATE OR REPLACE FUNCTION sys.bbf_tid_locked(tid)
RETURNS bool
AS 'babelfishpg_tsql', 'bbf_tid_locked' LANGUAGE C VOLATILE STRICT PARALLEL UNSAFE;

/* Table hints that lock: see table_hints.c. bbf_table_hint marks the hints of a table in a parsed query, and is gone before the query is planned. */
CREATE OR REPLACE FUNCTION sys.bbf_table_hint(pg_catalog.text, pg_catalog.int4)
RETURNS boolean
AS 'babelfishpg_tsql', 'bbf_table_hint' LANGUAGE C IMMUTABLE PARALLEL SAFE;

CREATE OR REPLACE FUNCTION sys.bbf_set_value(anyelement)
RETURNS anyelement
AS 'babelfishpg_tsql', 'bbf_set_value' LANGUAGE C STABLE;

CREATE OR REPLACE FUNCTION sys.bbf_assigned_value(anyelement)
RETURNS anyelement
AS 'babelfishpg_tsql', 'bbf_assigned_value' LANGUAGE C STABLE;

CREATE OR REPLACE FUNCTION sys.bbf_variable_now(pg_catalog.int4, anyelement)
RETURNS anyelement
AS 'babelfishpg_tsql', 'bbf_variable_now' LANGUAGE C STABLE;

CREATE OR REPLACE FUNCTION sys.bbf_assigned(VARIADIC "any")
RETURNS boolean
AS 'babelfishpg_tsql', 'bbf_assigned' LANGUAGE C VOLATILE;

CREATE OR REPLACE FUNCTION sys.bbf_row_free(pg_catalog.oid, pg_catalog.tid)
RETURNS boolean
AS 'babelfishpg_tsql', 'bbf_row_free' LANGUAGE C STABLE PARALLEL SAFE COST 100;

/* Guards of the UPDATE, DELETE and MERGE of a common table expression: see bbf_tid_current in pltsql_utils.c */
CREATE OR REPLACE FUNCTION sys.bbf_tid_current(tid, tid)
RETURNS boolean
AS 'babelfishpg_tsql', 'bbf_tid_current' LANGUAGE C VOLATILE PARALLEL UNSAFE COST 100000;

CREATE OR REPLACE FUNCTION sys.bbf_merge_source_only(tid)
RETURNS boolean
AS 'babelfishpg_tsql', 'bbf_merge_source_only' LANGUAGE C VOLATILE PARALLEL UNSAFE COST 100000;

/* Helpers of MERGE TOP (n): see bbf_merge_top_begin in pltsql_utils.c */
CREATE OR REPLACE FUNCTION sys.bbf_merge_top_begin(bigint)
RETURNS bigint
AS 'babelfishpg_tsql', 'bbf_merge_top_begin' LANGUAGE C VOLATILE PARALLEL UNSAFE;

CREATE OR REPLACE FUNCTION sys.bbf_merge_top_begin_percent(pg_catalog.float8, bigint)
RETURNS bigint
AS 'babelfishpg_tsql', 'bbf_merge_top_begin_percent' LANGUAGE C VOLATILE PARALLEL UNSAFE;

CREATE OR REPLACE FUNCTION sys.bbf_merge_top_take(bigint)
RETURNS boolean
AS 'babelfishpg_tsql', 'bbf_merge_top_take' LANGUAGE C VOLATILE PARALLEL UNSAFE;

-- sp_refreshview: SQL Server binds "SELECT *" of a view when the view is
-- created, and this procedure binds it again. The view is created again from
-- its text with ALTER VIEW, which keeps its permissions.
-- Binds the "SELECT *" of a view or a function again: the module is created
-- again from its text with ALTER, which keeps its permissions.
CREATE OR REPLACE PROCEDURE sys.babelfish_refresh_module(IN "@id" sys.int, IN "@keyword" sys.nvarchar(20))
LANGUAGE 'pltsql'
AS $$
BEGIN
	DECLARE @def nvarchar(max) = OBJECT_DEFINITION(@id);
	IF @def IS NULL
		RETURN 0;
	-- the text may start with comments (and a comment may say "view"): skip them
	DECLARE @start int = 1;
	DECLARE @end int;
	WHILE 1 = 1
	BEGIN
		WHILE SUBSTRING(@def, @start, 1) IN (N' ', NCHAR(9), NCHAR(10), NCHAR(13))
			SET @start = @start + 1;
		IF SUBSTRING(@def, @start, 2) = N'/*'
		BEGIN
			SET @end = CHARINDEX(N'*/', @def, @start + 2);
			IF @end = 0 RETURN 0;
			SET @start = @end + 2;
		END
		ELSE IF SUBSTRING(@def, @start, 2) = N'--'
		BEGIN
			SET @end = CHARINDEX(NCHAR(10), @def, @start);
			IF @end = 0 RETURN 0;
			SET @start = @end + 1;
		END
		ELSE
			BREAK;
	END
	DECLARE @rest nvarchar(max) = SUBSTRING(@def, @start, LEN(@def));
	DECLARE @pos int = PATINDEX(N'%[^a-zA-Z_]' + @keyword + N'[^a-zA-Z_0-9]%', N' ' + @rest);
	IF @pos = 0
		RETURN 0;
	DECLARE @sql nvarchar(max) = N'ALTER ' + SUBSTRING(@rest, @pos, LEN(@rest));
	EXEC sp_executesql @sql;
	RETURN 0;
END;
$$;

CREATE OR REPLACE PROCEDURE sys.sp_refreshview(IN "@viewname" sys.nvarchar(776))
LANGUAGE 'pltsql'
AS $$
BEGIN
	DECLARE @id int = OBJECT_ID(@viewname, N'V');
	IF @id IS NULL
	BEGIN
		DECLARE @msg nvarchar(400) = FORMATMESSAGE('The object ''%s'' does not exist in database ''%s'' or is invalid for this operation.', @viewname, DB_NAME());
		RAISERROR(@msg, 16, 1);
		RETURN 1;
	END
	EXEC sys.babelfish_refresh_module @id, N'view';
	RETURN 0;
END;
$$;
GRANT EXECUTE ON PROCEDURE sys.sp_refreshview(sys.nvarchar) TO PUBLIC;

-- sp_refreshsqlmodule: the body of a procedure or trigger is bound when it
-- runs, so only a view or a function has something to refresh.
CREATE OR REPLACE PROCEDURE sys.sp_refreshsqlmodule(IN "@name" sys.nvarchar(776), IN "@namespace" sys.nvarchar(20) DEFAULT NULL)
LANGUAGE 'pltsql'
AS $$
BEGIN
	IF @namespace IS NOT NULL AND UPPER(@namespace) IN (N'DATABASE_DDL_TRIGGER', N'SERVER_DDL_TRIGGER')
		RETURN 0;
	DECLARE @id int = OBJECT_ID(@name);
	DECLARE @type char(2) = NULL;
	IF @id IS NOT NULL
		SELECT @type = type FROM sys.all_objects WHERE object_id = @id;
	IF @id IS NULL OR @type NOT IN ('V', 'P', 'FN', 'IF', 'TF', 'TR', 'PC', 'FS', 'FT')
	BEGIN
		DECLARE @msg nvarchar(400) = FORMATMESSAGE('Could not find object ''%s'' or you do not have permission.', @name);
		RAISERROR(@msg, 16, 1);
		RETURN 1;
	END
	IF @type = 'V'
		EXEC sys.babelfish_refresh_module @id, N'view';
	ELSE IF @type IN ('FN', 'IF', 'TF')
		EXEC sys.babelfish_refresh_module @id, N'function';
	RETURN 0;
END;
$$;
GRANT EXECUTE ON PROCEDURE sys.sp_refreshsqlmodule(sys.nvarchar, sys.nvarchar) TO PUBLIC;

/* CRYPT_GEN_RANDOM(n [, seed]) */
CREATE OR REPLACE FUNCTION sys.crypt_gen_random(IN n sys.int, IN seed sys.varbinary DEFAULT NULL)
RETURNS sys.varbinary
AS 'babelfishpg_tsql', 'bbf_crypt_gen_random' LANGUAGE C VOLATILE PARALLEL SAFE;
GRANT EXECUTE ON FUNCTION sys.crypt_gen_random(sys.int, sys.varbinary) TO PUBLIC;

-- defaults are reported the way SQL Server writes them: ((5)), ('x')
/*
 * SQL Server writes the definition of a default in parentheses, and twice for
 * a numeric constant: ((5)), ('x'), (getdate()).  Do that for numeric and
 * string literals; any other expression is reported as the backend prints it.
 */
CREATE OR REPLACE FUNCTION sys.babelfish_default_definition(expr pg_catalog.text)
RETURNS pg_catalog.text
LANGUAGE sql IMMUTABLE PARALLEL SAFE AS
$$
  SELECT CASE
    WHEN expr ~ '^-?[0-9]+(\.[0-9]+)?$' THEN '((' || expr || '))'
    WHEN expr ~ '^N?''([^'']|'''')*''$' THEN '(' || expr || ')'
    /* a negative constant comes out of the backend as CAST('-1' AS int) */
    WHEN expr ~ '^CAST\(''-?[0-9]+(\.[0-9]+)?'' AS [A-Za-z0-9_(), ]+\)$' THEN '((' || pg_catalog.regexp_replace(expr, '^CAST\(''(-?[0-9.]+)''.*$', '\1') || '))'
    ELSE expr
  END
$$;
GRANT EXECUTE ON FUNCTION sys.babelfish_default_definition(pg_catalog.text) TO PUBLIC;

-- a default keeps the name the script gave it (stored as the comment of its pg_attrdef row)
create or replace view sys.default_constraints
AS
select CAST(COALESCE(obj_description(d.oid, 'pg_attrdef'), 'DF_' || tab.name || '_' || d.oid) as sys.sysname) as name
  , CAST(d.oid as int) as object_id
  , CAST(null as int) as principal_id
  , CAST(tab.schema_id as int) as schema_id
  , CAST(d.adrelid as int) as parent_object_id
  , CAST('D' as sys.bpchar(2)) as type
  , CAST('DEFAULT_CONSTRAINT' as sys.nvarchar(60)) AS type_desc
  , CAST(null as sys.datetime) as create_date
  , CAST(null as sys.datetime) as modified_date
  , CAST(0 as sys.bit) as is_ms_shipped
  , CAST(0 as sys.bit) as is_published
  , CAST(0 as sys.bit) as is_schema_published
  , CAST(d.adnum as int) as parent_column_id
  , /* tab.object_id and not d.adrelid: only the defaults of this database are decompiled, whatever is filtered on */
    CAST(sys.babelfish_default_definition(tsql_get_expr(d.adbin, CAST(tab.object_id AS oid))) as sys.nvarchar) as definition
  , CAST(CASE WHEN obj_description(d.oid, 'pg_attrdef') IS NULL THEN 1 ELSE 0 END as sys.bit) as is_system_named
from pg_catalog.pg_attrdef as d
inner join pg_attribute a on a.attrelid = d.adrelid and d.adnum = a.attnum
inner join sys.tables tab on d.adrelid = tab.object_id
WHERE a.atthasdef = 't' and a.attgenerated = ''
AND has_column_privilege(a.attrelid, a.attname, 'SELECT,INSERT,UPDATE,REFERENCES');
GRANT SELECT ON sys.default_constraints TO PUBLIC;

-- WAITFOR DELAY | TIME: see makeWaitForStmt in tsqlIface.cpp. The sleep is
-- done in slices so that a cancel (attention) or a timeout ends it.
CREATE OR REPLACE FUNCTION sys.bbf_waitfor_bad_time(val text) RETURNS void
AS 'babelfishpg_tsql', 'bbf_waitfor_bad_time' LANGUAGE C;
GRANT EXECUTE ON FUNCTION sys.bbf_waitfor_bad_time(text) TO PUBLIC;

CREATE OR REPLACE PROCEDURE sys.bbf_waitfor(kind text, val text)
AS $$
DECLARE
	secs float8;
	t time;
	remaining float8;
BEGIN
	BEGIN
		t := btrim(val)::time;
	EXCEPTION WHEN OTHERS THEN
		PERFORM sys.bbf_waitfor_bad_time(val);
	END;
	IF upper(kind) = 'DELAY' THEN
		secs := extract(epoch FROM t);
	ELSE
		secs := extract(epoch FROM (t - localtime));
		IF secs < 0 THEN
			secs := secs + 86400;
		END IF;
	END IF;
	remaining := secs;
	WHILE remaining > 0 LOOP
		PERFORM sys.babelfish_waitfor_sleep(least(remaining, 0.5), remaining = secs);
		remaining := remaining - 0.5;
	END LOOP;
END;
$$ LANGUAGE plpgsql;
GRANT EXECUTE ON PROCEDURE sys.bbf_waitfor(text, text) TO PUBLIC;

-- A constraint added WITH NOCHECK is not trusted until it is checked
CREATE OR replace view sys.foreign_keys AS
SELECT
  CAST(c.conname AS sys.SYSNAME) AS name
, CAST(c.oid AS INT) AS object_id
, CAST(NULL AS INT) AS principal_id
, CAST(sch.schema_id AS INT) AS schema_id
, CAST(c.conrelid AS INT) AS parent_object_id
, CAST('F' AS sys.bpchar(2)) AS type
, CAST('FOREIGN_KEY_CONSTRAINT' AS NVARCHAR(60)) AS type_desc
, CAST(NULL AS sys.DATETIME) AS create_date
, CAST(NULL AS sys.DATETIME) AS modify_date
, CAST(0 AS sys.BIT) AS is_ms_shipped
, CAST(0 AS sys.BIT) AS is_published
, CAST(0 AS sys.BIT) as is_schema_published
, CAST(c.confrelid AS INT) AS referenced_object_id
, CAST(c.conindid AS INT) AS key_index_id
, CAST(0 AS sys.BIT) AS is_disabled
, CAST(0 AS sys.BIT) AS is_not_for_replication
, CAST(CASE WHEN c.convalidated THEN 0 ELSE 1 END AS sys.BIT) AS is_not_trusted
, CAST(
    (CASE c.confdeltype
    WHEN 'a' THEN 0
    WHEN 'r' THEN 0
    WHEN 'c' THEN 1
    WHEN 'n' THEN 2
    WHEN 'd' THEN 3
    END) 
    AS sys.TINYINT) AS delete_referential_action
, CAST(
    (CASE c.confdeltype
    WHEN 'a' THEN 'NO_ACTION'
    WHEN 'r' THEN 'NO_ACTION'
    WHEN 'c' THEN 'CASCADE'
    WHEN 'n' THEN 'SET_NULL'
    WHEN 'd' THEN 'SET_DEFAULT'
    END) 
    AS sys.NVARCHAR(60)) AS delete_referential_action_desc
, CAST(
    (CASE c.confupdtype
    WHEN 'a' THEN 0
    WHEN 'r' THEN 0
    WHEN 'c' THEN 1
    WHEN 'n' THEN 2
    WHEN 'd' THEN 3
    END)
    AS sys.TINYINT) AS update_referential_action
, CAST(
    (CASE c.confupdtype
    WHEN 'a' THEN 'NO_ACTION'
    WHEN 'r' THEN 'NO_ACTION'
    WHEN 'c' THEN 'CASCADE'
    WHEN 'n' THEN 'SET_NULL'
    WHEN 'd' THEN 'SET_DEFAULT'
    END)
    AS sys.NVARCHAR(60)) update_referential_action_desc
, CAST(1 AS sys.BIT) AS is_system_named
FROM pg_constraint c
INNER JOIN sys.schemas sch ON sch.schema_id = c.connamespace
WHERE c.contype = 'f';
GRANT SELECT ON sys.foreign_keys TO PUBLIC;

CREATE or replace VIEW sys.check_constraints AS
SELECT CAST(c.conname as sys.sysname) as name
  , CAST(oid as integer) as object_id
  , CAST(NULL as integer) as principal_id 
  , CAST(c.connamespace as integer) as schema_id
  , CAST(conrelid as integer) as parent_object_id
  , CAST('C' as sys.bpchar(2)) as type
  , CAST('CHECK_CONSTRAINT' as sys.nvarchar(60)) as type_desc
  , CAST(null as sys.datetime) as create_date
  , CAST(null as sys.datetime) as modify_date
  , CAST(0 as sys.bit) as is_ms_shipped
  , CAST(0 as sys.bit) as is_published
  , CAST(0 as sys.bit) as is_schema_published
  , CAST(0 as sys.bit) as is_disabled
  , CAST(0 as sys.bit) as is_not_for_replication
  , CAST(CASE WHEN c.convalidated THEN 0 ELSE 1 END as sys.bit) as is_not_trusted
  , CAST(c.conkey[1] as integer) AS parent_column_id
  , /* the test of schema_id is always true, it keeps the constraints of other databases from being decompiled */
    CAST(CASE WHEN s.schema_id IS NOT NULL THEN tsql_get_constraintdef(c.oid) END as sys.nvarchar) AS definition
  , CAST(1 as sys.bit) as uses_database_collation
  , CAST(0 as sys.bit) as is_system_named
FROM pg_catalog.pg_constraint as c
INNER JOIN sys.schemas s on c.connamespace = s.schema_id
WHERE 
c.contype = 'c' and c.conrelid != 0;
GRANT SELECT ON sys.check_constraints TO PUBLIC;
-- column names keep the case they were created with (SqlClient 7 SqlBulkCopy matches them case-sensitively)
create or replace view sys.all_columns as
select CAST(c.oid as int) as object_id
  /* SQL Server keeps the case the column was created with; the original name is an attoption (bbf_original_name), Id must not come back as id */
  , CAST(COALESCE((SELECT pg_catalog.string_agg(CASE WHEN option LIKE 'bbf_original_name=%' THEN substring(option, 19) ELSE NULL END, ',')
                        FROM pg_catalog.unnest(a.attoptions) AS option), a.attname) as sys.sysname) as name
  , CAST(a.attnum as int) as column_id
  , CAST(t.oid as int) as system_type_id
  , CAST(t.oid as int) as user_type_id
  , CAST(sys.tsql_type_max_length_helper(coalesce(tsql_type_name, tsql_base_type_name), a.attlen, a.atttypmod) as smallint) as max_length
  , CAST(case
      when a.atttypmod != -1 then 
        sys.tsql_type_precision_helper(coalesce(tsql_type_name, tsql_base_type_name), a.atttypmod)
      else 
        sys.tsql_type_precision_helper(coalesce(tsql_type_name, tsql_base_type_name), t.typtypmod)
    end as sys.tinyint) as precision
  , CAST(case
      when a.atttypmod != -1 THEN 
        sys.tsql_type_scale_helper(coalesce(tsql_type_name, tsql_base_type_name), a.atttypmod, false)
      else 
        sys.tsql_type_scale_helper(coalesce(tsql_type_name, tsql_base_type_name), t.typtypmod, false)
    end as sys.tinyint) as scale
  , CAST(coll.collname as sys.sysname) as collation_name
  , case when a.attnotnull then CAST(0 as sys.bit) else CAST(1 as sys.bit) end as is_nullable
  , CAST(0 as sys.bit) as is_ansi_padded
  , CAST(0 as sys.bit) as is_rowguidcol
  , CAST(a.attidentity <> ''::"char" AS sys.bit) as is_identity
  , CAST(a.attgenerated <> ''::"char" AS sys.bit) as is_computed
  , CAST(0 as sys.bit) as is_filestream
  , CAST(0 as sys.bit) as is_replicated
  , CAST(0 as sys.bit) as is_non_sql_subscribed
  , CAST(0 as sys.bit) as is_merge_published
  , CAST(0 as sys.bit) as is_dts_replicated
  , CAST(0 as sys.bit) as is_xml_document
  , CAST(0 as int) as xml_collection_id
  , CAST(coalesce(d.oid, 0) as int) as default_object_id
  , CAST(coalesce((select oid from pg_constraint where conrelid = t.oid and contype = 'c' and a.attnum = any(conkey) limit 1), 0) as int) as rule_object_id
  , CAST(0 as sys.bit) as is_sparse
  , CAST(0 as sys.bit) as is_column_set
  , CAST(0 as sys.tinyint) as generated_always_type
  , CAST('NOT_APPLICABLE' as sys.nvarchar(60)) as generated_always_type_desc
from pg_attribute a
inner join pg_class c on c.oid = a.attrelid
inner join pg_type t on t.oid = a.atttypid
inner join pg_namespace s on s.oid = c.relnamespace
left join sys.babelfish_namespace_ext ext on (s.nspname = ext.nspname and ext.dbid = sys.db_id())
left join pg_attrdef d on c.oid = d.adrelid and a.attnum = d.adnum
left join pg_collation coll on coll.oid = a.attcollation
, sys.translate_pg_type_to_tsql(a.atttypid) AS tsql_type_name
, sys.translate_pg_type_to_tsql(t.typbasetype) AS tsql_base_type_name
where not a.attisdropped
and (s.nspname = 'sys' or ext.nspname is not null)
-- r = ordinary table, i = index, S = sequence, t = TOAST table, v = view, m = materialized view, c = composite type, f = foreign table, p = partitioned table
and c.relkind in ('r', 'v', 'm', 'f', 'p')
and c.relispartition = false
and has_column_privilege(quote_ident(s.nspname) ||'.'||quote_ident(c.relname), a.attname, 'SELECT,INSERT,UPDATE,REFERENCES')
and a.attnum > 0;
GRANT SELECT ON sys.all_columns TO PUBLIC;

CREATE OR REPLACE FUNCTION sys.columns_internal()
RETURNS TABLE (
    out_object_id int,
    out_name sys.sysname,
    out_column_id int,
    out_system_type_id int,
    out_user_type_id int,
    out_max_length smallint,
    out_precision sys.tinyint,
    out_scale sys.tinyint,
    out_collation_name sys.sysname,
    out_collation_id int,
    out_offset smallint,
    out_is_nullable sys.bit,
    out_is_ansi_padded sys.bit,
    out_is_rowguidcol sys.bit,
    out_is_identity sys.bit,
    out_is_computed sys.bit,
    out_is_filestream sys.bit,
    out_is_replicated sys.bit,
    out_is_non_sql_subscribed sys.bit,
    out_is_merge_published sys.bit,
    out_is_dts_replicated sys.bit,
    out_is_xml_document sys.bit,
    out_xml_collection_id int,
    out_default_object_id int,
    out_rule_object_id int,
    out_is_sparse sys.bit,
    out_is_column_set sys.bit,
    out_generated_always_type sys.tinyint,
    out_generated_always_type_desc sys.nvarchar(60),
    out_encryption_type int,
    out_encryption_type_desc sys.nvarchar(64),
    out_encryption_algorithm_name sys.sysname,
    out_column_encryption_key_id int,
    out_column_encryption_key_database_name sys.sysname,
    out_is_hidden sys.bit,
    out_is_masked sys.bit,
    out_graph_type int,
    out_graph_type_desc sys.nvarchar(60)
)
AS
$$
BEGIN
	RETURN QUERY
		SELECT CAST(c.oid AS int),
			CAST(COALESCE((SELECT pg_catalog.string_agg(CASE WHEN option LIKE 'bbf_original_name=%' THEN substring(option, 19) ELSE NULL END, ',')
                        FROM pg_catalog.unnest(a.attoptions) AS option), a.attname) AS sys.sysname),
			CAST(a.attnum AS int),
			CASE 
			WHEN tsql_type_name IS NOT NULL OR t.typbasetype = 0 THEN
				-- either tsql or PG base type 
				CAST(a.atttypid AS int)
			ELSE 
				CAST(t.typbasetype AS int)
			END,
			CAST(a.atttypid AS int),
			CASE
			WHEN a.atttypmod != -1 THEN 
				sys.tsql_type_max_length_helper(coalesce(tsql_type_name, tsql_base_type_name), a.attlen, a.atttypmod)
			ELSE 
				sys.tsql_type_max_length_helper(coalesce(tsql_type_name, tsql_base_type_name), a.attlen, t.typtypmod)
			END,
			CASE
			WHEN a.atttypmod != -1 THEN 
				sys.tsql_type_precision_helper(coalesce(tsql_type_name, tsql_base_type_name), a.atttypmod)
			ELSE 
				sys.tsql_type_precision_helper(coalesce(tsql_type_name, tsql_base_type_name), t.typtypmod)
			END,
			CASE
			WHEN a.atttypmod != -1 THEN 
				sys.tsql_type_scale_helper(coalesce(tsql_type_name, tsql_base_type_name), a.atttypmod, false)
			ELSE 
				sys.tsql_type_scale_helper(coalesce(tsql_type_name, tsql_base_type_name), t.typtypmod, false)
			END,
			CAST(coll.collname AS sys.sysname),
			CAST(a.attcollation AS int),
			CAST(a.attnum AS smallint),
			CAST(case when a.attnotnull then 0 else 1 end AS sys.bit),
			CAST(t.typname in ('bpchar', 'nchar', 'binary') AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(a.attidentity <> ''::"char" AS sys.bit),
			CAST(a.attgenerated <> ''::"char" AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS int),
			CAST(coalesce(d.oid, 0) AS int),
			CAST(coalesce((select oid from pg_constraint where conrelid = t.oid
						and contype = 'c' and a.attnum = any(conkey) limit 1), 0) AS int),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.tinyint),
			CAST('NOT_APPLICABLE' AS sys.nvarchar(60)),
			CAST(null AS int),
			CAST(null AS sys.nvarchar(64)),
			CAST(null AS sys.sysname),
			CAST(null AS int),
			CAST(null AS sys.sysname),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(null AS int),
			CAST(null AS sys.nvarchar(60))
		FROM pg_attribute a
		INNER JOIN pg_class c ON c.oid = a.attrelid
		INNER JOIN pg_type t ON t.oid = a.atttypid
		INNER JOIN sys.schemas sch on c.relnamespace = sch.schema_id 
		INNER JOIN sys.pg_namespace_ext ext on sch.schema_id = ext.oid 
		LEFT JOIN pg_attrdef d ON c.oid = d.adrelid AND a.attnum = d.adnum
		LEFT JOIN pg_collation coll ON coll.oid = a.attcollation
		, sys.translate_pg_type_to_tsql(a.atttypid) AS tsql_type_name
		, sys.translate_pg_type_to_tsql(t.typbasetype) AS tsql_base_type_name
		WHERE NOT a.attisdropped
		AND a.attnum > 0
		-- r = ordinary table, i = index, S = sequence, t = TOAST table, v = view, m = materialized view, c = composite type, f = foreign table, p = partitioned table
		AND c.relkind IN ('r', 'v', 'm', 'f', 'p')
		AND c.relispartition = false
		AND has_column_privilege(a.attrelid, a.attname, 'SELECT,INSERT,UPDATE,REFERENCES')
		union all
		-- system tables information
		SELECT CAST(c.oid AS int),
			CAST(a.attname AS sys.sysname),
			CAST(a.attnum AS int),
			CASE 
			WHEN tsql_type_name IS NOT NULL OR t.typbasetype = 0 THEN
				-- either tsql or PG base type 
				CAST(a.atttypid AS int)
			ELSE 
				CAST(t.typbasetype AS int)
			END,
			CAST(a.atttypid AS int),
			CASE
			WHEN a.atttypmod != -1 THEN 
				sys.tsql_type_max_length_helper(coalesce(tsql_type_name, tsql_base_type_name), a.attlen, a.atttypmod)
			ELSE 
				sys.tsql_type_max_length_helper(coalesce(tsql_type_name, tsql_base_type_name), a.attlen, t.typtypmod)
			END,
			CASE
			WHEN a.atttypmod != -1 THEN 
				sys.tsql_type_precision_helper(coalesce(tsql_type_name, tsql_base_type_name), a.atttypmod)
			ELSE 
				sys.tsql_type_precision_helper(coalesce(tsql_type_name, tsql_base_type_name), t.typtypmod)
			END,
			CASE
			WHEN a.atttypmod != -1 THEN 
				sys.tsql_type_scale_helper(coalesce(tsql_type_name, tsql_base_type_name), a.atttypmod, false)
			ELSE 
				sys.tsql_type_scale_helper(coalesce(tsql_type_name, tsql_base_type_name), t.typtypmod, false)
			END,
			CAST(coll.collname AS sys.sysname),
			CAST(a.attcollation AS int),
			CAST(a.attnum AS smallint),
			CAST(case when a.attnotnull then 0 else 1 end AS sys.bit),
			CAST(t.typname in ('bpchar', 'nchar', 'binary') AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(a.attidentity <> ''::"char" AS sys.bit),
			CAST(a.attgenerated <> ''::"char" AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS int),
			CAST(coalesce(d.oid, 0) AS int),
			CAST(coalesce((select oid from pg_constraint where conrelid = t.oid
						and contype = 'c' and a.attnum = any(conkey) limit 1), 0) AS int),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.tinyint),
			CAST('NOT_APPLICABLE' AS sys.nvarchar(60)),
			CAST(null AS int),
			CAST(null AS sys.nvarchar(64)),
			CAST(null AS sys.sysname),
			CAST(null AS int),
			CAST(null AS sys.sysname),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(null AS int),
			CAST(null AS sys.nvarchar(60))
		FROM pg_attribute a
		INNER JOIN pg_class c ON c.oid = a.attrelid
		INNER JOIN pg_type t ON t.oid = a.atttypid
		INNER JOIN pg_namespace nsp ON (nsp.oid = c.relnamespace and nsp.nspname = 'sys')
		LEFT JOIN pg_attrdef d ON c.oid = d.adrelid AND a.attnum = d.adnum
		LEFT JOIN pg_collation coll ON coll.oid = a.attcollation
		, sys.translate_pg_type_to_tsql(a.atttypid) AS tsql_type_name
		, sys.translate_pg_type_to_tsql(t.typbasetype) AS tsql_base_type_name
		WHERE NOT a.attisdropped
		AND a.attnum > 0
		AND c.relkind = 'r'
		AND has_column_privilege(a.attrelid, a.attname, 'SELECT,INSERT,UPDATE,REFERENCES');
END;
$$
language plpgsql STABLE;

-- sp_rename without @objtype: work out the type of the object from the name
CREATE OR REPLACE PROCEDURE sys.sp_rename(
	IN "@objname" sys.nvarchar(776) = NULL,
	IN "@newname" sys.SYSNAME = NULL,
	IN "@objtype" sys.varchar(13) DEFAULT NULL
)
LANGUAGE 'pltsql'
AS $$
BEGIN
	SET @objtype = sys.TRIM(@objtype);
	/*
	 * Without @objtype SQL Server works it out from the name: an object
	 * (table, view, procedure...), else table.column, else table.index, else
	 * a user defined data type.  Liquibase (Keycloak) renames tables this way.
	 */
	IF @objtype IS NULL
		BEGIN
			DECLARE @guess_parent sys.nvarchar(776);
			DECLARE @guess_sub sys.nvarchar(776) = sys.PARSENAME(@objname, 1);
			IF @objname IS NOT NULL AND OBJECT_ID(@objname) IS NOT NULL
				BEGIN
					SET @objtype = 'OBJECT';
				END
			ELSE IF @guess_sub IS NOT NULL AND CHARINDEX('.', @objname) > 0
				BEGIN
					SET @guess_parent = LEFT(@objname, LEN(@objname) - CHARINDEX('.', REVERSE(@objname)));
					IF OBJECT_ID(@guess_parent) IS NOT NULL
						BEGIN
							IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id = OBJECT_ID(@guess_parent) AND name = @guess_sub)
								SET @objtype = 'COLUMN';
							ELSE IF EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(@guess_parent) AND name = @guess_sub)
								SET @objtype = 'INDEX';
						END
				END
			IF @objtype IS NULL AND @guess_sub IS NOT NULL
				AND EXISTS (SELECT 1 FROM sys.types WHERE name = @guess_sub AND is_user_defined = 1)
				BEGIN
					SET @objtype = 'USERDATATYPE';
				END
			IF @objtype IS NULL
				BEGIN
					-- error 15225, as SQL Server reports it
					EXEC sys.babelfish_sp_rename_internal @objname, @newname, NULL, NULL, NULL;
				END
		END
	IF @objtype = 'STATISTICS'
		BEGIN
			THROW 33557097, N'Feature not supported: renaming object type Statistics', 1;
		END
	ELSE IF @objtype = 'DATABASE'
		BEGIN
			exec sys.sp_renamedb @objname, @newname;
		END
	ELSE
		BEGIN
			DECLARE @subname sys.nvarchar(776);
			DECLARE @schemaname sys.nvarchar(776);
			DECLARE @dbname sys.nvarchar(776);
			DECLARE @curr_relname sys.nvarchar(776);
			
			EXEC sys.babelfish_sp_rename_word_parse @objname, @objtype, @subname OUT, @curr_relname OUT, @schemaname OUT, @dbname OUT;

			DECLARE @currtype char(2);

			IF @objtype = 'COLUMN'
				BEGIN
					DECLARE @col_count INT;
					SELECT @col_count = COUNT(*)FROM INFORMATION_SCHEMA.COLUMNS WHERE TABLE_NAME = @curr_relname and COLUMN_NAME = @subname;
					IF @col_count < 0
						BEGIN
							THROW 33557097, N'There is no object with the given @objname.', 1;
						END
					SET @currtype = 'CO';
				END
			ELSE IF @objtype = 'INDEX'
				BEGIN
					DECLARE @relid INT = 0;
					DECLARE @index_count INT;
					SELECT @relid = object_id FROM sys.objects o1 INNER JOIN sys.schemas s1 ON o1.schema_id = s1.schema_id 
						WHERE s1.name = @schemaname AND o1.name = @curr_relname;
					IF @relid = 0
						BEGIN
							THROW 33557097, N'There is no object with the given @objname.', 1;
						END
					SELECT @index_count = COUNT(*) FROM pg_index i JOIN pg_class c ON i.indexrelid = c.oid
						WHERE i.indrelid = @relid AND c.relname = sys.babelfish_construct_unique_index_name(@subname, @curr_relname);
					IF @index_count < 0
						BEGIN
							THROW 33557097, N'There is no object with the given @objname.', 1;
						END
					SET @currtype = 'IX';
				END
			ELSE IF @objtype = 'USERDATATYPE'
				BEGIN
					DECLARE @alias_count INT;
					SELECT @alias_count = COUNT(*) FROM sys.types t1 INNER JOIN sys.schemas s1 ON t1.schema_id = s1.schema_id 
					WHERE s1.name = @schemaname AND t1.name = @subname;
					IF @alias_count > 1
						BEGIN
							THROW 33557097, N'There are multiple objects with the given @objname.', 1;
						END
					IF @alias_count < 1
						BEGIN
							THROW 33557097, N'There is no object with the given @objname.', 1;
						END
					SET @currtype = 'AL';				
				END
			ELSE IF @objtype = 'OBJECT'
				BEGIN
					DECLARE @count INT;
					SELECT type INTO #tempTable FROM sys.objects o1 INNER JOIN sys.schemas s1 ON o1.schema_id = s1.schema_id 
					WHERE s1.name = @schemaname AND o1.name = @subname;
					SELECT @count = COUNT(*) FROM #tempTable;

					IF @count < 1
						BEGIN
							-- sys.objects does not show routines which current user cannot execute but
							-- roles like db_ddladmin allow renaming a procedure even though they cannot
							-- execute it, so search again in pg_proc if count is zero
							DROP TABLE #tempTable;
							SELECT CAST(CASE 
											WHEN p.prokind = 'p' THEN 'P'
											WHEN p.prokind = 'a' THEN 'AF'
											WHEN format_type(p.prorettype, NULL) = 'trigger' THEN 'TR'
											ELSE 'FN'
										END as sys.bpchar(2)) AS type INTO #tempTable
							FROM pg_proc p INNER JOIN sys.schemas s1 ON p.pronamespace = s1.schema_id
							WHERE s1.name = @schemaname AND CAST(p.proname AS sys.sysname) = @subname;
							SELECT @count = COUNT(*) FROM #tempTable;
						END
					IF @count > 1
						BEGIN
							THROW 33557097, N'There are multiple objects with the given @objname.', 1;
						END
					IF @count < 1
						BEGIN
							-- TABLE TYPE: check if there is a match in sys.table_types (if we cannot alter sys.objects table_type naming)
							SELECT @count = COUNT(*) FROM sys.table_types tt1 INNER JOIN sys.schemas s1 ON tt1.schema_id = s1.schema_id 
							WHERE s1.name = @schemaname AND tt1.name = @subname;
							IF @count > 1
								BEGIN
									THROW 33557097, N'There are multiple objects with the given @objname.', 1;
								END
							ELSE IF @count < 1
								BEGIN
									THROW 33557097, N'There is no object with the given @objname.', 1;
								END
							ELSE
								BEGIN
									SET @currtype = 'TT'
								END
						END
					IF @currtype IS NULL
						BEGIN
							SELECT @currtype = type from #tempTable;
						END
					IF @currtype = 'TR' OR @currtype = 'TA'
						BEGIN
							DECLARE @physical_schema_name sys.nvarchar(776) = '';
							SELECT @physical_schema_name = nspname FROM sys.babelfish_namespace_ext WHERE dbid = sys.db_id() AND orig_name = @schemaname;
							SELECT @curr_relname = relname FROM pg_catalog.pg_trigger tr LEFT JOIN pg_catalog.pg_class c ON tr.tgrelid = c.oid LEFT JOIN pg_catalog.pg_namespace n ON c.relnamespace = n.oid 
							WHERE tr.tgname = @subname AND n.nspname = @physical_schema_name;
						END
				END
			ELSE
				BEGIN
					THROW 33557097, N'Provided @objtype is not currently supported in Babelfish', 1;
				END
			EXEC sys.babelfish_sp_rename_internal @subname, @newname, @schemaname, @currtype, @curr_relname;
			PRINT 'Caution: Changing any part of an object name could break scripts and stored procedures.';
		END
END;
$$;
GRANT EXECUTE on PROCEDURE sys.sp_rename(IN sys.nvarchar(776), IN sys.SYSNAME, IN sys.varchar(13)) TO PUBLIC;

-- fn_helpcollations: SQL Server spelling of the names, case-insensitive name column
create or replace function sys.babelfish_collation_display_name(IN collname pg_catalog.text)
returns pg_catalog.text
AS
$$
    select (select pg_catalog.string_agg(
            case when t ~ '^(bbf|sql|ci|cs|ai|as|bin|bin2|sc|ws|ks|kss|wss|utf8|cp[0-9]+|prc|xjis|vi)$'
                 then pg_catalog.upper(t) else pg_catalog.initcap(t) end, '_' order by ord)
         from pg_catalog.regexp_split_to_table(collname, '_') with ordinality as x(t, ord))
$$
LANGUAGE SQL IMMUTABLE STRICT PARALLEL SAFE;


DO $$
DECLARE
    exception_message text;
BEGIN
    ALTER FUNCTION sys.fn_helpcollations() RENAME TO fn_helpcollations_deprecated_in_6_1_0;
EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS
    exception_message = MESSAGE_TEXT;
    RAISE WARNING '%', exception_message;
END;
$$;

create or replace function sys.fn_helpcollations()
returns table (Name sys.SYSNAME, Description sys.NVARCHAR(1000))
AS
$$
BEGIN
    return query select CAST(sys.babelfish_collation_display_name(h.Name) AS sys.SYSNAME),
                        CAST(h.Description AS sys.NVARCHAR(1000))
                 from sys.babelfish_helpcollation h;
END
$$
LANGUAGE 'plpgsql' STABLE;

CALL sys.babelfish_drop_deprecated_object('function', 'sys', 'fn_helpcollations_deprecated_in_6_1_0');

-- sp_statistics reports the original index name (bbf_original_rel_name) so long names are not cut
CREATE OR REPLACE VIEW sys.sp_statistics_view AS
SELECT
CAST(t3."TABLE_CATALOG" AS sys.sysname) AS TABLE_QUALIFIER,
CAST(t3."TABLE_SCHEMA" AS sys.sysname) AS TABLE_OWNER,
CAST(t3."TABLE_NAME" AS sys.sysname) AS TABLE_NAME,
CAST(NULL AS smallint) AS NON_UNIQUE,
CAST(NULL AS sys.sysname) AS INDEX_QUALIFIER,
CAST(NULL AS sys.sysname) AS INDEX_NAME,
CAST(0 AS smallint) AS TYPE,
CAST(NULL AS smallint) AS SEQ_IN_INDEX,
CAST(NULL AS sys.sysname) AS COLUMN_NAME,
CAST(NULL AS sys.varchar(1)) AS COLLATION,
CAST(t1.reltuples AS int) AS CARDINALITY,
CAST(t1.relpages AS int) AS PAGES,
CAST(NULL AS sys.varchar(128)) AS FILTER_CONDITION
FROM pg_catalog.pg_class t1
    JOIN sys.schemas s1 ON s1.schema_id = t1.relnamespace
    JOIN information_schema_tsql.columns_internal t3 ON (t1.oid = t3."TABLE_OID")
    , generate_series(0,31) seq -- SQL server has max 32 columns per index
UNION
SELECT
CAST(t4."TABLE_CATALOG" AS sys.sysname) AS TABLE_QUALIFIER,
CAST(t4."TABLE_SCHEMA" AS sys.sysname) AS TABLE_OWNER,
CAST(t4."TABLE_NAME" AS sys.sysname) AS TABLE_NAME,
CASE
WHEN t5.indisunique = 't' THEN CAST(0 AS smallint)
ELSE CAST(1 AS smallint)
END AS NON_UNIQUE,
CAST(t1.relname AS sys.sysname) AS INDEX_QUALIFIER,
-- the index name created by CREATE INDEX is re-mapped, find it (by checking
-- the ones not in pg_constraint) and restoring it back before display
CAST(COALESCE((SELECT pg_catalog.string_agg(CASE WHEN option LIKE 'bbf_original_rel_name=%' THEN substring(option, 23) END, ',')
                    FROM unnest(t6.reloptions) AS option),
              CASE WHEN t8.oid > 0 THEN t6.relname
                   ELSE pg_catalog.SUBSTRING(t6.relname,1,LENGTH(t6.relname)-32-LENGTH(t1.relname)) END) AS sys.sysname) AS INDEX_NAME,
CASE
WHEN t5.indisclustered = 't' THEN CAST(1 AS smallint)
ELSE CAST(3 AS smallint)
END AS TYPE,
CAST(seq + 1 AS smallint) AS SEQ_IN_INDEX,
CAST(t4."COLUMN_NAME" AS sys.sysname) AS COLUMN_NAME,
CAST('A' AS sys.varchar(1)) AS COLLATION,
CAST(t7.n_distinct AS int) AS CARDINALITY,
CAST(0 AS int) AS PAGES, --not supported
CAST(NULL AS sys.varchar(128)) AS FILTER_CONDITION
FROM pg_catalog.pg_class t1
    JOIN sys.schemas s1 ON s1.schema_id = t1.relnamespace
    JOIN pg_catalog.pg_roles t3 ON t1.relowner = t3.oid
    JOIN information_schema_tsql.columns_internal t4 ON (t1.oid = t4."TABLE_OID")
	JOIN (pg_catalog.pg_index t5 JOIN
		pg_catalog.pg_class t6 ON t5.indexrelid = t6.oid) ON t1.oid = t5.indrelid
	JOIN pg_catalog.pg_namespace nsp ON (t1.relnamespace = nsp.oid)
	LEFT JOIN pg_catalog.pg_stats t7 ON (t1.relname = t7.tablename AND t7.schemaname = nsp.nspname)
	LEFT JOIN pg_catalog.pg_constraint t8 ON t5.indexrelid = t8.conindid
    , generate_series(0,31) seq -- SQL server has max 32 columns per index
WHERE CAST(t4."ORDINAL_POSITION" AS smallint) = ANY (t5.indkey)
    AND CAST(t4."ORDINAL_POSITION" AS smallint) = t5.indkey[seq];
GRANT SELECT on sys.sp_statistics_view TO PUBLIC;

-- sys.stats lists the statistics of every index
CREATE OR REPLACE VIEW sys.stats
AS
/*
 * Every index has a statistics object of the same name and id on SQL Server
 * (the JDBC driver joins sys.indexes to sys.stats on the name, so an empty view
 * hides every index from DatabaseMetaData.getIndexInfo and from Liquibase).
 * Only the statistics that belong to indexes exist here: auto-created and
 * user-created statistics are not emulated.
 */
SELECT
   CAST(i.object_id as INT) AS object_id,
   CAST(i.name as SYSNAME) AS name,
   CAST(i.index_id as INT) AS stats_id,
   CAST(0 as sys.BIT) AS auto_created,
   CAST(0 as sys.BIT) AS user_created,
   CAST(0 as sys.BIT) AS no_recompute,
   CAST(i.has_filter as sys.BIT) AS has_filter,
   CAST(i.filter_definition as sys.NVARCHAR) AS filter_definition,
   CAST(0 as sys.BIT) AS is_temporary,
   CAST(0 as sys.BIT) AS is_incremental,
   CAST(0 as sys.BIT) AS has_persisted_sample,
   CAST(0 as INT) AS stats_generation_method,
   CAST('SQL Server' as sys.VARCHAR(255)) AS stats_generation_method_desc
FROM sys.indexes i
JOIN pg_catalog.pg_class c ON c.oid = i.object_id
WHERE i.name IS NOT NULL
  /* not the catalogs of Babelfish itself */
  AND c.relnamespace <> (SELECT oid FROM pg_catalog.pg_namespace WHERE nspname = 'sys');
GRANT SELECT ON sys.stats TO PUBLIC;

CREATE OR REPLACE VIEW sys.syscomments AS
/*
 * Compatibility view: the text of views, procedures, defaults and check
 * constraints in chunks of 4000 characters.  xorm (Gitea) joins default
 * constraints to it on every start to read a column default.  Only the
 * definition text exists here: encrypted, compressed and ctext (the binary
 * copy) are always empty.
 *
 * The rows and the texts are those of sys.all_sql_modules,
 * sys.default_constraints and sys.check_constraints.  They are read from the
 * catalogs in one SELECT, and the members of the UNION ALL are plain tables,
 * because only then an id from a join reaches the indexes on oid; a UNION of
 * the three views is computed in full for each query.  Nothing is decompiled
 * before the object is known to belong to this database and to be visible to
 * the user.
 */
SELECT
    CAST(x.id AS int) AS id
  , CAST(CASE WHEN x.kind IN ('D', 'C') THEN 0 ELSE 1 END AS smallint) AS number
  , CAST(k + 1 AS smallint) AS colid
  , CAST(0 AS smallint) AS status
  , CAST(NULL AS sys.varbinary(8000)) AS ctext
  , CAST(2 AS smallint) AS texttype
  , CAST(0 AS smallint) AS language
  , CAST(0 AS sys.bit) AS encrypted
  , CAST(0 AS sys.bit) AS compressed
  , CAST(pg_catalog.substr(s.text, k * 4000 + 1, 4000) AS sys.nvarchar(4000)) AS text
FROM (
    SELECT oid AS id, 'D'::"char" AS kind, adrelid AS relid, CAST(NULL AS oid) AS funcid, CAST(NULL AS oid) AS nspid, adnum AS num, adbin AS expr FROM pg_catalog.pg_attrdef
    UNION ALL
    SELECT oid, 'C'::"char", conrelid, CAST(NULL AS oid), connamespace, CAST(NULL AS int2), CAST(NULL AS pg_catalog.pg_node_tree) FROM pg_catalog.pg_constraint
    UNION ALL
    SELECT oid, 'V'::"char", oid, CAST(NULL AS oid), relnamespace, CAST(NULL AS int2), CAST(NULL AS pg_catalog.pg_node_tree) FROM pg_catalog.pg_class
    UNION ALL
    SELECT oid, 'P'::"char", CAST(NULL AS oid), oid, pronamespace, CAST(NULL AS int2), CAST(NULL AS pg_catalog.pg_node_tree) FROM pg_catalog.pg_proc
    UNION ALL
    SELECT oid, 'T'::"char", CAST(NULL AS oid), tgfoid, CAST(NULL AS oid), CAST(NULL AS int2), CAST(NULL AS pg_catalog.pg_node_tree) FROM pg_catalog.pg_trigger
) x
LEFT JOIN pg_catalog.pg_class c ON c.oid = x.relid
LEFT JOIN pg_catalog.pg_proc p ON p.oid = x.funcid
INNER JOIN pg_catalog.pg_namespace nsp ON nsp.oid = COALESCE(x.nspid, c.relnamespace, p.pronamespace)
LEFT JOIN sys.babelfish_namespace_ext ext ON (ext.nspname = nsp.nspname AND ext.dbid = sys.db_id())
LEFT JOIN pg_catalog.pg_attribute a ON (a.attrelid = x.relid AND a.attnum = x.num)
LEFT JOIN sys.babelfish_view_def vd ON (x.kind = 'V' AND vd.dbid = ext.dbid AND vd.schema_name = ext.orig_name
    AND vd.object_name = CAST(c.relname AS sys.sysname) COLLATE sys.database_default)
-- IS TRUE: otherwise the signature of each function is computed to hash it
LEFT JOIN sys.babelfish_function_ext f ON (f.nspname = nsp.nspname AND f.funcname = p.proname
    AND (f.funcsignature = sys.babelfish_get_pltsql_function_signature(p.oid) COLLATE "C") IS TRUE)
-- OFFSET 0: otherwise each use of the text below computes it again
CROSS JOIN LATERAL (SELECT CASE x.kind
    WHEN 'D' THEN sys.babelfish_default_definition(sys.tsql_get_expr(x.expr, x.relid))
    WHEN 'C' THEN sys.tsql_get_constraintdef(x.id)
    WHEN 'V' THEN COALESCE(CAST(vd.definition AS pg_catalog.text), '')
    ELSE COALESCE(CAST(f.definition AS pg_catalog.text), '')
  END AS text OFFSET 0) s
CROSS JOIN LATERAL pg_catalog.generate_series(0, CASE WHEN s.text IS NULL THEN -1 ELSE GREATEST(pg_catalog.length(s.text) - 1, 0) / 4000 END) AS k
WHERE CASE x.kind
    WHEN 'D' THEN
      ext.nspname IS NOT NULL AND c.relkind IN ('r', 'p') AND NOT c.relispartition AND a.atthasdef AND a.attgenerated = ''
      AND has_table_privilege(c.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER')
      AND has_column_privilege(a.attrelid, a.attname, 'SELECT,INSERT,UPDATE,REFERENCES')
      -- not a table type
      AND NOT (c.relkind = 'r' AND EXISTS (SELECT 1 FROM pg_catalog.pg_depend dep
                                           WHERE dep.classid = 'pg_catalog.pg_class'::pg_catalog.regclass AND dep.objid = x.relid AND dep.deptype = 'i'))
    WHEN 'C' THEN ext.nspname IS NOT NULL AND x.relid <> 0
    WHEN 'V' THEN
      c.relkind = 'v' AND (ext.nspname IS NOT NULL OR nsp.nspname = 'sys')
      AND has_table_privilege(c.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER')
    -- a function that is a trigger is shown with the id of the trigger
    ELSE
      (ext.nspname IS NOT NULL OR (nsp.nspname = 'sys' AND p.proname <> 'pltsql_call_handler'))
      AND (p.prorettype = 'pg_catalog.trigger'::pg_catalog.regtype) = (x.kind = 'T')
      AND p.prokind <> 'a' AND has_function_privilege(p.oid, 'EXECUTE')
  END;
GRANT SELECT ON sys.syscomments TO PUBLIC;

-- collation names in the SQL Server spelling (Latin1_General_CS_AS) in every catalog that shows one
CREATE OR REPLACE VIEW information_schema_tsql.columns_internal AS
	SELECT c.oid AS "TABLE_OID",
			CAST(nc.dbname AS sys.nvarchar(128)) AS "TABLE_CATALOG",
			CAST(ext.orig_name AS sys.nvarchar(128)) AS "TABLE_SCHEMA",
			CAST(
				COALESCE(
					(SELECT PG_CATALOG.string_agg(
						CASE
						WHEN option LIKE 'bbf_original_rel_name=%' THEN substring(option, 23 /* prefix length */)
						ELSE NULL
						END, ',')
					FROM unnest(c.reloptions) AS option),
					c.relname)
				AS sys.nvarchar(128)) AS "TABLE_NAME",

			CAST(
				COALESCE(
					(SELECT PG_CATALOG.string_agg(
						CASE
						WHEN option LIKE 'bbf_original_name=%' THEN substring(option, 19 /* prefix length */)
						ELSE NULL
						END, ',')
					FROM unnest(a.attoptions) AS option),
					a.attname)
				AS sys.nvarchar(128)) AS "COLUMN_NAME",

			CAST(a.attnum AS int) AS "ORDINAL_POSITION",
			CAST(CASE WHEN a.attgenerated = '' THEN pg_get_expr(ad.adbin, ad.adrelid) END AS sys.nvarchar(4000)) AS "COLUMN_DEFAULT",
			CAST(CASE WHEN a.attnotnull OR (t.typtype = 'd' AND t.typnotnull) THEN 'NO' ELSE 'YES' END
				AS varchar(3))
				AS "IS_NULLABLE",

			CAST(
				CASE WHEN tsql_type_name = 'sysname' THEN sys.translate_pg_type_to_tsql(t.typbasetype)
				WHEN tsql_type_name.tsql_type_name IS NULL THEN format_type(t.oid, NULL::integer)
				ELSE tsql_type_name END
				AS sys.nvarchar(128))
				AS "DATA_TYPE",

			CAST(
				information_schema_tsql._pgtsql_char_max_length(tsql_type_name, true_typmod)
				AS int)
				AS "CHARACTER_MAXIMUM_LENGTH",

			CAST(
				information_schema_tsql._pgtsql_char_octet_length(tsql_type_name, true_typmod)
				AS int)
				AS "CHARACTER_OCTET_LENGTH",

			CAST(
				/* Handle Tinyint separately */
				information_schema_tsql._pgtsql_numeric_precision(tsql_type_name, true_typid, true_typmod)
				AS sys.tinyint)
				AS "NUMERIC_PRECISION",

			CAST(
				information_schema_tsql._pgtsql_numeric_precision_radix(tsql_type_name, true_typid, true_typmod)
				AS smallint)
				AS "NUMERIC_PRECISION_RADIX",

			CAST(
				information_schema_tsql._pgtsql_numeric_scale(tsql_type_name, true_typid, true_typmod)
				AS int)
				AS "NUMERIC_SCALE",

			CAST(
				information_schema_tsql._pgtsql_datetime_precision(tsql_type_name, true_typmod)
				AS smallint)
				AS "DATETIME_PRECISION",

			CAST(null AS sys.nvarchar(128)) AS "CHARACTER_SET_CATALOG",
			CAST(null AS sys.nvarchar(128)) AS "CHARACTER_SET_SCHEMA",
			/*
			 * TODO: We need to first create mapping of collation name to char-set name;
			 * Until then return null.
			 */
			CAST(null AS sys.nvarchar(128)) AS "CHARACTER_SET_NAME",

			CAST(NULL as sys.nvarchar(128)) AS "COLLATION_CATALOG",
			CAST(NULL as sys.nvarchar(128)) AS "COLLATION_SCHEMA",

			/* Returns Babelfish specific collation name. */
			CAST(sys.babelfish_collation_display_name(co.collname) AS sys.nvarchar(128)) AS "COLLATION_NAME",

			CAST(CASE WHEN t.typtype = 'd' AND nt.nspname <> 'pg_catalog' AND nt.nspname <> 'sys'
				THEN nc.dbname ELSE null END
				AS sys.nvarchar(128)) AS "DOMAIN_CATALOG",
			CAST(CASE WHEN t.typtype = 'd' AND nt.nspname <> 'pg_catalog' AND nt.nspname <> 'sys'
				THEN ext.orig_name ELSE null END
				AS sys.nvarchar(128)) AS "DOMAIN_SCHEMA",
			CAST(CASE WHEN t.typtype = 'd' AND nt.nspname <> 'pg_catalog' AND nt.nspname <> 'sys'
				THEN t.typname ELSE null END
				AS sys.nvarchar(128)) AS "DOMAIN_NAME"

	FROM (pg_attribute a LEFT JOIN pg_attrdef ad ON attrelid = adrelid AND attnum = adnum)
		JOIN (pg_class c JOIN sys.pg_namespace_ext nc ON (c.relnamespace = nc.oid)) ON a.attrelid = c.oid
		JOIN (pg_type t JOIN pg_namespace nt ON (t.typnamespace = nt.oid)) ON a.atttypid = t.oid
		LEFT JOIN (pg_type bt JOIN pg_namespace nbt ON (bt.typnamespace = nbt.oid))
			ON (t.typtype = 'd' AND t.typbasetype = bt.oid)
		LEFT JOIN pg_collation co on co.oid = a.attcollation
		LEFT OUTER JOIN sys.babelfish_namespace_ext ext on nc.nspname = ext.nspname,
		information_schema_tsql._pgtsql_truetypid(nt, a, t) AS true_typid,
		information_schema_tsql._pgtsql_truetypmod(nt, a, t) AS true_typmod,
		sys.translate_pg_type_to_tsql(true_typid) AS tsql_type_name

	WHERE (NOT pg_is_other_temp_schema(nc.oid))
		AND a.attnum > 0 AND NOT a.attisdropped
		AND c.relkind IN ('r', 'v', 'p')
		AND c.relispartition = false
		AND (pg_has_role(c.relowner, 'USAGE')
			OR has_column_privilege(c.oid, a.attnum,
									'SELECT, INSERT, UPDATE, REFERENCES'))
		AND ext.dbid =sys.db_id();

CREATE OR REPLACE VIEW information_schema_tsql.domains AS
	SELECT CAST(nc.dbname AS sys.nvarchar(128)) AS "DOMAIN_CATALOG",
		CAST(ext.orig_name AS sys.nvarchar(128)) AS "DOMAIN_SCHEMA",
		CAST(t.typname AS sys.sysname) AS "DOMAIN_NAME",
		CAST(case when is_tbl_type THEN 'table type' ELSE tsql_type_name END AS sys.sysname) AS "DATA_TYPE",

		CAST(information_schema_tsql._pgtsql_char_max_length(tsql_type_name, t.typtypmod)
			AS int)
		AS "CHARACTER_MAXIMUM_LENGTH",

		CAST(information_schema_tsql._pgtsql_char_octet_length(tsql_type_name, t.typtypmod)
			AS int)
		AS "CHARACTER_OCTET_LENGTH",

		CAST(NULL as sys.nvarchar(128)) AS "COLLATION_CATALOG",
		CAST(NULL as sys.nvarchar(128)) AS "COLLATION_SCHEMA",

		/* Returns Babelfish specific collation name. */
		CAST(
			CASE co.collname
				WHEN 'default' THEN sys.babelfish_collation_display_name(current_setting('babelfishpg_tsql.server_collation_name'))
				ELSE sys.babelfish_collation_display_name(co.collname)
			END
		AS sys.nvarchar(128)) AS "COLLATION_NAME",

		CAST(null AS sys.varchar(6)) AS "CHARACTER_SET_CATALOG",
		CAST(null AS sys.varchar(3)) AS "CHARACTER_SET_SCHEMA",
		/*
		 * TODO: We need to first create mapping of collation name to char-set name;
		 * Until then return null.
		 */
		CAST(null AS sys.nvarchar(128)) AS "CHARACTER_SET_NAME",

		CAST(information_schema_tsql._pgtsql_numeric_precision(tsql_type_name, t.typbasetype, t.typtypmod)
			AS sys.tinyint)
		AS "NUMERIC_PRECISION",

		CAST(information_schema_tsql._pgtsql_numeric_precision_radix(tsql_type_name, t.typbasetype, t.typtypmod)
			AS smallint)
		AS "NUMERIC_PRECISION_RADIX",

		CAST(information_schema_tsql._pgtsql_numeric_scale(tsql_type_name, t.typbasetype, t.typtypmod)
			AS int)
		AS "NUMERIC_SCALE",

		CAST(information_schema_tsql._pgtsql_datetime_precision(tsql_type_name, t.typtypmod)
			AS smallint)
		AS "DATETIME_PRECISION",

		CAST(case when is_tbl_type THEN NULL ELSE t.typdefault END AS sys.nvarchar(4000)) AS "DOMAIN_DEFAULT"

		FROM (pg_type t JOIN sys.pg_namespace_ext nc ON t.typnamespace = nc.oid)
		LEFT JOIN pg_collation co ON t.typcollation = co.oid
		LEFT JOIN sys.babelfish_namespace_ext ext on nc.nspname = ext.nspname,
		sys.translate_pg_type_to_tsql(t.typbasetype) AS tsql_type_name,
		sys.is_table_type(t.typrelid) as is_tbl_type

		WHERE (pg_has_role(t.typowner, 'USAGE')
			OR has_type_privilege(t.oid, 'USAGE'))
		AND (t.typtype = 'd' OR is_tbl_type)
		AND ext.dbid = sys.db_id();

GRANT SELECT ON information_schema_tsql.domains TO PUBLIC;

CREATE OR REPLACE VIEW information_schema_tsql.routines AS
    SELECT CAST(nc.dbname AS sys.nvarchar(128)) AS "SPECIFIC_CATALOG",
           CAST(ext.orig_name AS sys.nvarchar(128)) AS "SPECIFIC_SCHEMA",
           CAST(p.proname AS sys.nvarchar(128)) AS "SPECIFIC_NAME",
           CAST(nc.dbname AS sys.nvarchar(128)) AS "ROUTINE_CATALOG",
           CAST(ext.orig_name AS sys.nvarchar(128)) AS "ROUTINE_SCHEMA",
           CAST(p.proname AS sys.nvarchar(128)) AS "ROUTINE_NAME",
           CAST(CASE p.prokind WHEN 'f' THEN 'FUNCTION' WHEN 'p' THEN 'PROCEDURE' END
           	 AS sys.nvarchar(20)) AS "ROUTINE_TYPE",
           CAST(NULL AS sys.nvarchar(128)) AS "MODULE_CATALOG",
           CAST(NULL AS sys.nvarchar(128)) AS "MODULE_SCHEMA",
           CAST(NULL AS sys.nvarchar(128)) AS "MODULE_NAME",
           CAST(NULL AS sys.nvarchar(128)) AS "UDT_CATALOG",
           CAST(NULL AS sys.nvarchar(128)) AS "UDT_SCHEMA",
           CAST(NULL AS sys.nvarchar(128)) AS "UDT_NAME",
	   CAST(case when is_tbl_type THEN 'table' when p.prokind = 'p' THEN NULL ELSE tsql_type_name END AS sys.nvarchar(128)) AS "DATA_TYPE",
           CAST(information_schema_tsql._pgtsql_char_max_length_for_routines(tsql_type_name, true_typmod)
                 AS int)
           AS "CHARACTER_MAXIMUM_LENGTH",
           CAST(information_schema_tsql._pgtsql_char_octet_length_for_routines(tsql_type_name, true_typmod)
                 AS int)
           AS "CHARACTER_OCTET_LENGTH",
           CAST(NULL AS sys.nvarchar(128)) AS "COLLATION_CATALOG",
           CAST(NULL AS sys.nvarchar(128)) AS "COLLATION_SCHEMA",
           CAST(
                 CASE co.collname
                       WHEN 'default' THEN sys.babelfish_collation_display_name(current_setting('babelfishpg_tsql.server_collation_name'))
                       ELSE sys.babelfish_collation_display_name(co.collname)
                 END
            AS sys.nvarchar(128)) AS "COLLATION_NAME",
            CAST(NULL AS sys.nvarchar(128)) AS "CHARACTER_SET_CATALOG",
            CAST(NULL AS sys.nvarchar(128)) AS "CHARACTER_SET_SCHEMA",
	    /*
                 * TODO: We need to first create mapping of collation name to char-set name;
                 * Until then return null.
            */
	    CAST(case when tsql_type_name IN ('nchar','nvarchar') THEN 'UNICODE' when tsql_type_name IN ('char','varchar') THEN 'iso_1' ELSE NULL END AS sys.nvarchar(128)) AS "CHARACTER_SET_NAME",
	    CAST(information_schema_tsql._pgtsql_numeric_precision(tsql_type_name, t.oid, true_typmod)
                        AS smallint)
            AS "NUMERIC_PRECISION",
	    CAST(information_schema_tsql._pgtsql_numeric_precision_radix(tsql_type_name, case when t.typtype = 'd' THEN t.typbasetype ELSE t.oid END, true_typmod)
                        AS smallint)
            AS "NUMERIC_PRECISION_RADIX",
            CAST(information_schema_tsql._pgtsql_numeric_scale(tsql_type_name, t.oid, true_typmod)
                        AS smallint)
            AS "NUMERIC_SCALE",
            CAST(information_schema_tsql._pgtsql_datetime_precision(tsql_type_name, true_typmod)
                        AS smallint)
            AS "DATETIME_PRECISION",
	    CAST(NULL AS sys.nvarchar(30)) AS "INTERVAL_TYPE",
            CAST(NULL AS smallint) AS "INTERVAL_PRECISION",
            CAST(NULL AS sys.nvarchar(128)) AS "TYPE_UDT_CATALOG",
            CAST(NULL AS sys.nvarchar(128)) AS "TYPE_UDT_SCHEMA",
            CAST(NULL AS sys.nvarchar(128)) AS "TYPE_UDT_NAME",
            CAST(NULL AS sys.nvarchar(128)) AS "SCOPE_CATALOG",
            CAST(NULL AS sys.nvarchar(128)) AS "SCOPE_SCHEMA",
            CAST(NULL AS sys.nvarchar(128)) AS "SCOPE_NAME",
            CAST(NULL AS bigint) AS "MAXIMUM_CARDINALITY",
            CAST(NULL AS sys.nvarchar(128)) AS "DTD_IDENTIFIER",
            CAST(CASE WHEN l.lanname = 'sql' THEN 'SQL' WHEN l.lanname = 'pltsql' THEN 'SQL' ELSE 'EXTERNAL' END AS sys.nvarchar(30)) AS "ROUTINE_BODY",
            CAST(f.definition AS sys.nvarchar(4000)) AS "ROUTINE_DEFINITION",
            CAST(NULL AS sys.nvarchar(128)) AS "EXTERNAL_NAME",
            CAST(NULL AS sys.nvarchar(30)) AS "EXTERNAL_LANGUAGE",
            CAST(NULL AS sys.nvarchar(30)) AS "PARAMETER_STYLE",
            CAST(CASE WHEN p.provolatile = 'i' THEN 'YES' ELSE 'NO' END AS sys.nvarchar(10)) AS "IS_DETERMINISTIC",
	    CAST(CASE p.prokind WHEN 'p' THEN 'MODIFIES' ELSE 'READS' END AS sys.nvarchar(30)) AS "SQL_DATA_ACCESS",
            CAST(CASE WHEN p.prokind <> 'p' THEN
              CASE WHEN p.proisstrict THEN 'YES' ELSE 'NO' END END AS sys.nvarchar(10)) AS "IS_NULL_CALL",
            CAST(NULL AS sys.nvarchar(128)) AS "SQL_PATH",
            CAST('YES' AS sys.nvarchar(10)) AS "SCHEMA_LEVEL_ROUTINE",
            CAST(CASE p.prokind WHEN 'f' THEN 0 WHEN 'p' THEN -1 END AS smallint) AS "MAX_DYNAMIC_RESULT_SETS",
            CAST('NO' AS sys.nvarchar(10)) AS "IS_USER_DEFINED_CAST",
            CAST('NO' AS sys.nvarchar(10)) AS "IS_IMPLICITLY_INVOCABLE",
            CAST(NULL AS sys.datetime) AS "CREATED",
            CAST(NULL AS sys.datetime) AS "LAST_ALTERED"

       FROM sys.pg_namespace_ext nc LEFT JOIN sys.babelfish_namespace_ext ext ON nc.nspname = ext.nspname,
            pg_proc p inner join sys.schemas sch on sch.schema_id = p.pronamespace
	    inner join sys.all_objects ao on ao.object_id = CAST(p.oid AS INT)
		LEFT JOIN sys.babelfish_function_ext f ON p.proname = f.funcname AND sch.schema_id::regnamespace::name = f.nspname
			AND sys.babelfish_get_pltsql_function_signature(p.oid) = f.funcsignature COLLATE "C",
            pg_language l,
            pg_type t LEFT JOIN pg_collation co ON t.typcollation = co.oid,
            sys.translate_pg_type_to_tsql(t.oid) AS tsql_type_name,
            sys.tsql_get_returnTypmodValue(p.oid) AS true_typmod,
	    sys.is_table_type(t.typrelid) as is_tbl_type

       WHERE
            (case p.prokind 
	       when 'p' then true 
	       when 'a' then false
               else 
    	           (case format_type(p.prorettype, null) 
	   	      when 'trigger' then false 
	   	      else true 
   		    end) 
            end)  
            AND (NOT pg_is_other_temp_schema(nc.oid))
            AND has_function_privilege(p.oid, 'EXECUTE')
            AND (pg_has_role(t.typowner, 'USAGE')
            OR has_type_privilege(t.oid, 'USAGE'))
            AND ext.dbid = sys.db_id()
	    AND p.prolang = l.oid
            AND p.prorettype = t.oid
            AND p.pronamespace = nc.oid
	    AND CAST(ao.is_ms_shipped as INT) = 0;

GRANT SELECT ON information_schema_tsql.routines TO PUBLIC;

create or replace view sys.all_columns as
select CAST(c.oid as int) as object_id
  /* SQL Server keeps the case the column was created with; the original name is an attoption (bbf_original_name), Id must not come back as id */
  , CAST(COALESCE((SELECT pg_catalog.string_agg(CASE WHEN option LIKE 'bbf_original_name=%' THEN substring(option, 19) ELSE NULL END, ',')
                        FROM pg_catalog.unnest(a.attoptions) AS option), a.attname) as sys.sysname) as name
  , CAST(a.attnum as int) as column_id
  , CAST(t.oid as int) as system_type_id
  , CAST(t.oid as int) as user_type_id
  , CAST(sys.tsql_type_max_length_helper(coalesce(tsql_type_name, tsql_base_type_name), a.attlen, a.atttypmod) as smallint) as max_length
  , CAST(case
      when a.atttypmod != -1 then 
        sys.tsql_type_precision_helper(coalesce(tsql_type_name, tsql_base_type_name), a.atttypmod)
      else 
        sys.tsql_type_precision_helper(coalesce(tsql_type_name, tsql_base_type_name), t.typtypmod)
    end as sys.tinyint) as precision
  , CAST(case
      when a.atttypmod != -1 THEN 
        sys.tsql_type_scale_helper(coalesce(tsql_type_name, tsql_base_type_name), a.atttypmod, false)
      else 
        sys.tsql_type_scale_helper(coalesce(tsql_type_name, tsql_base_type_name), t.typtypmod, false)
    end as sys.tinyint) as scale
  , CAST(sys.babelfish_collation_display_name(coll.collname) as sys.sysname) as collation_name
  , case when a.attnotnull then CAST(0 as sys.bit) else CAST(1 as sys.bit) end as is_nullable
  , CAST(0 as sys.bit) as is_ansi_padded
  , CAST(0 as sys.bit) as is_rowguidcol
  , CAST(a.attidentity <> ''::"char" AS sys.bit) as is_identity
  , CAST(a.attgenerated <> ''::"char" AS sys.bit) as is_computed
  , CAST(0 as sys.bit) as is_filestream
  , CAST(0 as sys.bit) as is_replicated
  , CAST(0 as sys.bit) as is_non_sql_subscribed
  , CAST(0 as sys.bit) as is_merge_published
  , CAST(0 as sys.bit) as is_dts_replicated
  , CAST(0 as sys.bit) as is_xml_document
  , CAST(0 as int) as xml_collection_id
  , CAST(coalesce(d.oid, 0) as int) as default_object_id
  , CAST(coalesce((select oid from pg_constraint where conrelid = t.oid and contype = 'c' and a.attnum = any(conkey) limit 1), 0) as int) as rule_object_id
  , CAST(0 as sys.bit) as is_sparse
  , CAST(0 as sys.bit) as is_column_set
  , CAST(0 as sys.tinyint) as generated_always_type
  , CAST('NOT_APPLICABLE' as sys.nvarchar(60)) as generated_always_type_desc
from pg_attribute a
inner join pg_class c on c.oid = a.attrelid
inner join pg_type t on t.oid = a.atttypid
inner join pg_namespace s on s.oid = c.relnamespace
left join sys.babelfish_namespace_ext ext on (s.nspname = ext.nspname and ext.dbid = sys.db_id())
left join pg_attrdef d on c.oid = d.adrelid and a.attnum = d.adnum
left join pg_collation coll on coll.oid = a.attcollation
, sys.translate_pg_type_to_tsql(a.atttypid) AS tsql_type_name
, sys.translate_pg_type_to_tsql(t.typbasetype) AS tsql_base_type_name
where not a.attisdropped
and (s.nspname = 'sys' or ext.nspname is not null)
-- r = ordinary table, i = index, S = sequence, t = TOAST table, v = view, m = materialized view, c = composite type, f = foreign table, p = partitioned table
and c.relkind in ('r', 'v', 'm', 'f', 'p')
and c.relispartition = false
and has_column_privilege(quote_ident(s.nspname) ||'.'||quote_ident(c.relname), a.attname, 'SELECT,INSERT,UPDATE,REFERENCES')
and a.attnum > 0;
GRANT SELECT ON sys.all_columns TO PUBLIC;

-- internal function in order to workaround BABEL-1597
CREATE OR REPLACE FUNCTION sys.columns_internal()
RETURNS TABLE (
    out_object_id int,
    out_name sys.sysname,
    out_column_id int,
    out_system_type_id int,
    out_user_type_id int,
    out_max_length smallint,
    out_precision sys.tinyint,
    out_scale sys.tinyint,
    out_collation_name sys.sysname,
    out_collation_id int,
    out_offset smallint,
    out_is_nullable sys.bit,
    out_is_ansi_padded sys.bit,
    out_is_rowguidcol sys.bit,
    out_is_identity sys.bit,
    out_is_computed sys.bit,
    out_is_filestream sys.bit,
    out_is_replicated sys.bit,
    out_is_non_sql_subscribed sys.bit,
    out_is_merge_published sys.bit,
    out_is_dts_replicated sys.bit,
    out_is_xml_document sys.bit,
    out_xml_collection_id int,
    out_default_object_id int,
    out_rule_object_id int,
    out_is_sparse sys.bit,
    out_is_column_set sys.bit,
    out_generated_always_type sys.tinyint,
    out_generated_always_type_desc sys.nvarchar(60),
    out_encryption_type int,
    out_encryption_type_desc sys.nvarchar(64),
    out_encryption_algorithm_name sys.sysname,
    out_column_encryption_key_id int,
    out_column_encryption_key_database_name sys.sysname,
    out_is_hidden sys.bit,
    out_is_masked sys.bit,
    out_graph_type int,
    out_graph_type_desc sys.nvarchar(60)
)
AS
$$
BEGIN
	RETURN QUERY
		SELECT CAST(c.oid AS int),
			CAST(COALESCE((SELECT pg_catalog.string_agg(CASE WHEN option LIKE 'bbf_original_name=%' THEN substring(option, 19) ELSE NULL END, ',')
                        FROM pg_catalog.unnest(a.attoptions) AS option), a.attname) AS sys.sysname),
			CAST(a.attnum AS int),
			CASE 
			WHEN tsql_type_name IS NOT NULL OR t.typbasetype = 0 THEN
				-- either tsql or PG base type 
				CAST(a.atttypid AS int)
			ELSE 
				CAST(t.typbasetype AS int)
			END,
			CAST(a.atttypid AS int),
			CASE
			WHEN a.atttypmod != -1 THEN 
				sys.tsql_type_max_length_helper(coalesce(tsql_type_name, tsql_base_type_name), a.attlen, a.atttypmod)
			ELSE 
				sys.tsql_type_max_length_helper(coalesce(tsql_type_name, tsql_base_type_name), a.attlen, t.typtypmod)
			END,
			CASE
			WHEN a.atttypmod != -1 THEN 
				sys.tsql_type_precision_helper(coalesce(tsql_type_name, tsql_base_type_name), a.atttypmod)
			ELSE 
				sys.tsql_type_precision_helper(coalesce(tsql_type_name, tsql_base_type_name), t.typtypmod)
			END,
			CASE
			WHEN a.atttypmod != -1 THEN 
				sys.tsql_type_scale_helper(coalesce(tsql_type_name, tsql_base_type_name), a.atttypmod, false)
			ELSE 
				sys.tsql_type_scale_helper(coalesce(tsql_type_name, tsql_base_type_name), t.typtypmod, false)
			END,
			CAST(sys.babelfish_collation_display_name(coll.collname) AS sys.sysname),
			CAST(a.attcollation AS int),
			CAST(a.attnum AS smallint),
			CAST(case when a.attnotnull then 0 else 1 end AS sys.bit),
			CAST(t.typname in ('bpchar', 'nchar', 'binary') AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(a.attidentity <> ''::"char" AS sys.bit),
			CAST(a.attgenerated <> ''::"char" AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS int),
			CAST(coalesce(d.oid, 0) AS int),
			CAST(coalesce((select oid from pg_constraint where conrelid = t.oid
						and contype = 'c' and a.attnum = any(conkey) limit 1), 0) AS int),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.tinyint),
			CAST('NOT_APPLICABLE' AS sys.nvarchar(60)),
			CAST(null AS int),
			CAST(null AS sys.nvarchar(64)),
			CAST(null AS sys.sysname),
			CAST(null AS int),
			CAST(null AS sys.sysname),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(null AS int),
			CAST(null AS sys.nvarchar(60))
		FROM pg_attribute a
		INNER JOIN pg_class c ON c.oid = a.attrelid
		INNER JOIN pg_type t ON t.oid = a.atttypid
		INNER JOIN sys.schemas sch on c.relnamespace = sch.schema_id 
		INNER JOIN sys.pg_namespace_ext ext on sch.schema_id = ext.oid 
		LEFT JOIN pg_attrdef d ON c.oid = d.adrelid AND a.attnum = d.adnum
		LEFT JOIN pg_collation coll ON coll.oid = a.attcollation
		, sys.translate_pg_type_to_tsql(a.atttypid) AS tsql_type_name
		, sys.translate_pg_type_to_tsql(t.typbasetype) AS tsql_base_type_name
		WHERE NOT a.attisdropped
		AND a.attnum > 0
		-- r = ordinary table, i = index, S = sequence, t = TOAST table, v = view, m = materialized view, c = composite type, f = foreign table, p = partitioned table
		AND c.relkind IN ('r', 'v', 'm', 'f', 'p')
		AND c.relispartition = false
		AND has_column_privilege(a.attrelid, a.attname, 'SELECT,INSERT,UPDATE,REFERENCES')
		union all
		-- system tables information
		SELECT CAST(c.oid AS int),
			CAST(a.attname AS sys.sysname),
			CAST(a.attnum AS int),
			CASE 
			WHEN tsql_type_name IS NOT NULL OR t.typbasetype = 0 THEN
				-- either tsql or PG base type 
				CAST(a.atttypid AS int)
			ELSE 
				CAST(t.typbasetype AS int)
			END,
			CAST(a.atttypid AS int),
			CASE
			WHEN a.atttypmod != -1 THEN 
				sys.tsql_type_max_length_helper(coalesce(tsql_type_name, tsql_base_type_name), a.attlen, a.atttypmod)
			ELSE 
				sys.tsql_type_max_length_helper(coalesce(tsql_type_name, tsql_base_type_name), a.attlen, t.typtypmod)
			END,
			CASE
			WHEN a.atttypmod != -1 THEN 
				sys.tsql_type_precision_helper(coalesce(tsql_type_name, tsql_base_type_name), a.atttypmod)
			ELSE 
				sys.tsql_type_precision_helper(coalesce(tsql_type_name, tsql_base_type_name), t.typtypmod)
			END,
			CASE
			WHEN a.atttypmod != -1 THEN 
				sys.tsql_type_scale_helper(coalesce(tsql_type_name, tsql_base_type_name), a.atttypmod, false)
			ELSE 
				sys.tsql_type_scale_helper(coalesce(tsql_type_name, tsql_base_type_name), t.typtypmod, false)
			END,
			CAST(sys.babelfish_collation_display_name(coll.collname) AS sys.sysname),
			CAST(a.attcollation AS int),
			CAST(a.attnum AS smallint),
			CAST(case when a.attnotnull then 0 else 1 end AS sys.bit),
			CAST(t.typname in ('bpchar', 'nchar', 'binary') AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(a.attidentity <> ''::"char" AS sys.bit),
			CAST(a.attgenerated <> ''::"char" AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS int),
			CAST(coalesce(d.oid, 0) AS int),
			CAST(coalesce((select oid from pg_constraint where conrelid = t.oid
						and contype = 'c' and a.attnum = any(conkey) limit 1), 0) AS int),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.tinyint),
			CAST('NOT_APPLICABLE' AS sys.nvarchar(60)),
			CAST(null AS int),
			CAST(null AS sys.nvarchar(64)),
			CAST(null AS sys.sysname),
			CAST(null AS int),
			CAST(null AS sys.sysname),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(null AS int),
			CAST(null AS sys.nvarchar(60))
		FROM pg_attribute a
		INNER JOIN pg_class c ON c.oid = a.attrelid
		INNER JOIN pg_type t ON t.oid = a.atttypid
		INNER JOIN pg_namespace nsp ON (nsp.oid = c.relnamespace and nsp.nspname = 'sys')
		LEFT JOIN pg_attrdef d ON c.oid = d.adrelid AND a.attnum = d.adnum
		LEFT JOIN pg_collation coll ON coll.oid = a.attcollation
		, sys.translate_pg_type_to_tsql(a.atttypid) AS tsql_type_name
		, sys.translate_pg_type_to_tsql(t.typbasetype) AS tsql_base_type_name
		WHERE NOT a.attisdropped
		AND a.attnum > 0
		AND c.relkind = 'r'
		AND has_column_privilege(a.attrelid, a.attname, 'SELECT,INSERT,UPDATE,REFERENCES');
END;
$$
language plpgsql STABLE;

create or replace view sys.databases as
select
  CAST(d.name as SYS.SYSNAME) as name
  , CAST(sys.db_id(d.name) as INT) as database_id
  , CAST(NULL as INT) as source_database_id
  , cast(s.sid as SYS.VARBINARY(85)) as owner_sid
  , CAST(d.crdate AS SYS.DATETIME) as create_date
  , CAST(s.cmptlevel AS SYS.TINYINT) as compatibility_level
  , CAST(sys.babelfish_collation_display_name(c.collname) as SYS.SYSNAME) as collation_name
  , CAST(0 AS SYS.TINYINT)  as user_access
  , CAST('MULTI_USER' AS SYS.NVARCHAR(60)) as user_access_desc
  , CAST(0 AS SYS.BIT) as is_read_only
  , CAST(COALESCE((o.options ->> 'auto_close')::INT, 0) AS SYS.BIT) as is_auto_close_on
  , CAST(COALESCE((o.options ->> 'auto_shrink')::INT, 0) AS SYS.BIT) as is_auto_shrink_on
  , CAST(0 AS SYS.TINYINT) as state
  , CAST('ONLINE' AS SYS.NVARCHAR(60)) as state_desc
  , CAST(
	  	CASE 
			WHEN pg_is_in_recovery() is false THEN 0 
			WHEN pg_is_in_recovery() is true THEN 1 
		END 
	AS SYS.BIT) as is_in_standby
  , CAST(0 AS SYS.BIT) as is_cleanly_shutdown
  , CAST(0 AS SYS.BIT) as is_supplemental_logging_enabled
  , CAST(1 AS SYS.TINYINT) as snapshot_isolation_state
  , CAST('ON' AS SYS.NVARCHAR(60)) as snapshot_isolation_state_desc
  , CAST(1 AS SYS.BIT) as is_read_committed_snapshot_on
  , CAST(COALESCE((o.options ->> 'recovery_model')::INT, 1) AS SYS.TINYINT) as recovery_model
  , CAST(CASE (o.options ->> 'recovery_model')::INT WHEN 2 THEN 'BULK_LOGGED' WHEN 3 THEN 'SIMPLE' ELSE 'FULL' END AS SYS.NVARCHAR(60)) as recovery_model_desc
  , CAST(COALESCE((o.options ->> 'page_verify')::INT, 0) AS SYS.TINYINT) as page_verify_option
  , CAST(CASE (o.options ->> 'page_verify')::INT WHEN 0 THEN 'NONE' WHEN 1 THEN 'TORN_PAGE_DETECTION' WHEN 2 THEN 'CHECKSUM' END AS SYS.NVARCHAR(60)) as page_verify_option_desc
  , CAST(COALESCE((o.options ->> 'auto_create_statistics')::INT, 1) AS SYS.BIT) as is_auto_create_stats_on
  , CAST(0 AS SYS.BIT) as is_auto_create_stats_incremental_on
  , CAST(COALESCE((o.options ->> 'auto_update_statistics')::INT, 0) AS SYS.BIT) as is_auto_update_stats_on
  , CAST(COALESCE((o.options ->> 'auto_update_statistics_async')::INT, 0) AS SYS.BIT) as is_auto_update_stats_async_on
  , CAST(0 AS SYS.BIT) as is_ansi_null_default_on
  , CAST(0 AS SYS.BIT) as is_ansi_nulls_on
  , CAST(0 AS SYS.BIT) as is_ansi_padding_on
  , CAST(0 AS SYS.BIT) as is_ansi_warnings_on
  , CAST(0 AS SYS.BIT) as is_arithabort_on
  , CAST(0 AS SYS.BIT) as is_concat_null_yields_null_on
  , CAST(0 AS SYS.BIT) as is_numeric_roundabort_on
  , CAST(0 AS SYS.BIT) as is_quoted_identifier_on
  , CAST(0 AS SYS.BIT) as is_recursive_triggers_on
  , CAST(0 AS SYS.BIT) as is_cursor_close_on_commit_on
  , CAST(0 AS SYS.BIT) as is_local_cursor_default
  , CAST(0 AS SYS.BIT) as is_fulltext_enabled
  , CAST(0 AS SYS.BIT) as is_trustworthy_on
  , CAST(0 AS SYS.BIT) as is_db_chaining_on
  , CAST(COALESCE((o.options ->> 'parameterization_forced')::INT, 0) AS SYS.BIT) as is_parameterization_forced
  , CAST(0 AS SYS.BIT) as is_master_key_encrypted_by_server
  , CAST(0 AS SYS.BIT) as is_query_store_on
  , CAST(0 AS SYS.BIT) as is_published
  , CAST(0 AS SYS.BIT) as is_subscribed
  , CAST(0 AS SYS.BIT) as is_merge_published
  , CAST(0 AS SYS.BIT) as is_distributor
  , CAST(0 AS SYS.BIT) as is_sync_with_backup
  /* every SQL Server database has a service broker GUID; derive a stable one from the name, as there is no broker */
  , CAST(pg_catalog.md5('service_broker:' || d.name) AS SYS.UNIQUEIDENTIFIER) as service_broker_guid
  , CAST(0 AS SYS.BIT) as is_broker_enabled
  , CAST(0 AS SYS.TINYINT) as log_reuse_wait
  , CAST('NOTHING' AS SYS.NVARCHAR(60)) as log_reuse_wait_desc
  , CAST(0 AS SYS.BIT) as is_date_correlation_on
  , CAST(0 AS SYS.BIT) as is_cdc_enabled
  , CAST(0 AS SYS.BIT) as is_encrypted
  , CAST(0 AS SYS.BIT) as is_honor_broker_priority_on
  , CAST(NULL AS SYS.UNIQUEIDENTIFIER) as replica_id
  , CAST(NULL AS SYS.UNIQUEIDENTIFIER) as group_database_id
  , CAST(NULL AS INT) as resource_pool_id
  , CAST(NULL AS SMALLINT) as default_language_lcid
  , CAST(NULL AS SYS.NVARCHAR(128)) as default_language_name
  , CAST(NULL AS INT) as default_fulltext_language_lcid
  , CAST(NULL AS SYS.NVARCHAR(128)) as default_fulltext_language_name
  , CAST(NULL AS SYS.BIT) as is_nested_triggers_on
  , CAST(NULL AS SYS.BIT) as is_transform_noise_words_on
  , CAST(NULL AS SMALLINT) as two_digit_year_cutoff
  , CAST(0 AS SYS.TINYINT) as containment
  , CAST('NONE' AS SYS.NVARCHAR(60)) as containment_desc
  , CAST(COALESCE((o.options ->> 'target_recovery_time')::INT, 0) AS INT) as target_recovery_time_in_seconds
  , CAST(0 AS INT) as delayed_durability
  , CAST('DISABLED' AS SYS.NVARCHAR(60)) as delayed_durability_desc
  , CAST(0 AS SYS.BIT) as is_memory_optimized_elevate_to_snapshot_on
  , CAST(0 AS SYS.BIT) as is_federation_member
  , CAST(0 AS SYS.BIT) as is_remote_data_archive_enabled
  , CAST(0 AS SYS.BIT) as is_mixed_page_allocation_on
  , CAST(0 AS SYS.BIT) as is_temporal_history_retention_enabled
  , CAST(0 AS INT) as catalog_collation_type
  , CAST('Not Applicable' AS SYS.NVARCHAR(60)) as catalog_collation_type_desc
  , CAST(NULL AS SYS.NVARCHAR(128)) as physical_database_name
  , CAST(0 AS SYS.BIT) as is_result_set_caching_on
  , CAST(0 AS SYS.BIT) as is_accelerated_database_recovery_on
  , CAST(0 AS SYS.BIT) as is_tempdb_spill_to_remote_store
  , CAST(0 AS SYS.BIT) as is_stale_page_detection_on
  , CAST(0 AS SYS.BIT) as is_memory_optimized_enabled
  , CAST(0 AS SYS.BIT) as is_ledger_on
 from sys.babelfish_sysdatabases d 
 INNER JOIN sys.sysdatabases s on d.dbid = s.dbid
 LEFT OUTER JOIN pg_catalog.pg_collation c ON d.default_collation = c.collname
 /* values set by ALTER DATABASE ... SET */
 CROSS JOIN LATERAL (SELECT NULLIF(d.properties, '')::pg_catalog.jsonb AS options) AS o;
GRANT SELECT ON sys.databases TO PUBLIC;

-- the clustered index of a table is the one its statement declared (sys.indexes, index_columns, partitions, sp_statistics)
/*
 * Is this the clustered index of its table?  The statement decides: CLUSTERED
 * and NONCLUSTERED are kept as the bbf_clustered storage parameter (1 or 0).
 * Without either keyword a PRIMARY KEY is clustered, unless the table declares
 * another clustered index (or has a clustered columnstore index), and every
 * other index is not.  Only one index of a table is the clustered one.
 */
CREATE OR REPLACE FUNCTION sys.babelfish_index_is_clustered(idx pg_catalog.oid)
RETURNS pg_catalog.bool
LANGUAGE sql STABLE PARALLEL SAFE STRICT AS
$$
  SELECT CASE
    WHEN 'bbf_columnstore=clustered' = ANY(c.reloptions) THEN true
    WHEN 'bbf_clustered=1' = ANY(c.reloptions) THEN
      NOT EXISTS (SELECT 1 FROM pg_catalog.pg_index o JOIN pg_catalog.pg_class oc ON oc.oid = o.indexrelid
                  WHERE o.indrelid = i.indrelid AND o.indexrelid < i.indexrelid
                    AND ('bbf_clustered=1' = ANY(oc.reloptions) OR 'bbf_columnstore=clustered' = ANY(oc.reloptions)))
    WHEN 'bbf_clustered=0' = ANY(c.reloptions) THEN false
    ELSE i.indisprimary AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_index o JOIN pg_catalog.pg_class oc ON oc.oid = o.indexrelid
                  WHERE o.indrelid = i.indrelid
                    AND ('bbf_clustered=1' = ANY(oc.reloptions) OR 'bbf_columnstore=clustered' = ANY(oc.reloptions)))
  END
  FROM pg_catalog.pg_index i JOIN pg_catalog.pg_class c ON c.oid = i.indexrelid
  WHERE i.indexrelid = idx
$$;
GRANT EXECUTE ON FUNCTION sys.babelfish_index_is_clustered(pg_catalog.oid) TO PUBLIC;

create or replace view sys.indexes as
-- Get all indexes from all system and user tables
with index_id_map as MATERIALIZED(
  select
    indexrelid,
    case
      when c then 1
      else 1+row_number() over(partition by indrelid, c order by indexrelid)
    end as index_id
  from (select indexrelid, indrelid, sys.babelfish_index_is_clustered(indexrelid) as c from pg_index) t
)
select
  cast(X.indrelid as int) as object_id
  , cast(
		coalesce(
			(select pg_catalog.string_agg(
				case
					when option like 'bbf_original_rel_name=%' then substring(option, 23 /* prefix length */)
					else null
				end, ',')
			from unnest(I.reloptions) as option),
			I.relname)
		AS sys.sysname) AS name
  -- emulated columnstore indexes are marked with the bbf_columnstore reloption
  , cast(case
      when 'bbf_columnstore=clustered' = any(I.reloptions) then 5
      when 'bbf_columnstore=nonclustered' = any(I.reloptions) then 6
      when imap.index_id = 1 then 1
      else 2
    end as sys.tinyint) as type
  , cast(case
      when 'bbf_columnstore=clustered' = any(I.reloptions) then 'CLUSTERED COLUMNSTORE'
      when 'bbf_columnstore=nonclustered' = any(I.reloptions) then 'NONCLUSTERED COLUMNSTORE'
      when imap.index_id = 1 then 'CLUSTERED'
      else 'NONCLUSTERED'
    end as sys.nvarchar(60)) as type_desc
  , cast(X.indisunique as sys.bit) as is_unique
  , cast(case when ps.scheme_id is null then 1 else ps.scheme_id end as int) as data_space_id
  , cast(0 as sys.bit) as ignore_dup_key
  , cast(X.indisprimary as sys.bit) as is_primary_key
  , cast(case when const.oid is null then 0 else 1 end as sys.bit) as is_unique_constraint
  , cast(0 as sys.tinyint) as fill_factor
  , cast(case
      when X.indpred is null then 0
      when 'bbf_columnstore=clustered' = any(I.reloptions) then 0
      when 'bbf_columnstore=nonclustered' = any(I.reloptions) then 0
      else 1
    end as sys.bit) as is_padded
  , cast(case when X.indisready then 0 else 1 end as sys.bit) as is_disabled
  , cast(0 as sys.bit) as is_hypothetical
  , cast(1 as sys.bit) as allow_row_locks
  , cast(1 as sys.bit) as allow_page_locks
  , cast(0 as sys.bit) as has_filter
  , cast(null as sys.nvarchar) as filter_definition
  , cast(0 as sys.bit) as auto_created
  , cast(case when 'bbf_columnstore=clustered' = any(I.reloptions) then 1 else imap.index_id end as int) as index_id
from pg_index X 
inner join index_id_map imap on imap.indexrelid = X.indexrelid
inner join pg_class I on I.oid = X.indexrelid
inner join pg_class ptbl on ptbl.oid = X.indrelid and ptbl.relispartition = false
inner join pg_namespace nsp on nsp.oid = I.relnamespace
left join sys.babelfish_namespace_ext ext on (nsp.nspname = ext.nspname and ext.dbid = sys.db_id())
left join sys.babelfish_partition_depend pd on
  (ext.orig_name  = pd.schema_name COLLATE sys.database_default
   and CAST(ptbl.relname AS sys.nvarchar(128)) = pd.table_name COLLATE sys.database_default and pd.dbid = sys.db_id() and ptbl.relkind = 'p')
left join sys.babelfish_partition_scheme ps on (ps.partition_scheme_name = pd.partition_scheme_name and ps.dbid = sys.db_id())
-- check if index is a unique constraint
left join pg_constraint const on const.conindid = I.oid and const.contype = 'u'
where 
-- index is active
X.indislive 
-- filter to get all the objects that belong to sys or babelfish schemas
and (nsp.nspname = 'sys' or ext.nspname is not null)

union all 
-- Create HEAP entries for each system and user table
select
  cast(t.oid as int) as object_id
  , cast(null as sys.sysname) as name
  , cast(0 as sys.tinyint) as type
  , cast('HEAP' as sys.nvarchar(60)) as type_desc
  , cast(0 as sys.bit) as is_unique
  , cast(case when ps.scheme_id is null then 1 else ps.scheme_id end as int) as data_space_id
  , cast(0 as sys.bit) as ignore_dup_key
  , cast(0 as sys.bit) as is_primary_key
  , cast(0 as sys.bit) as is_unique_constraint
  , cast(0 as sys.tinyint) as fill_factor
  , cast(0 as sys.bit) as is_padded
  , cast(0 as sys.bit) as is_disabled
  , cast(0 as sys.bit) as is_hypothetical
  , cast(1 as sys.bit) as allow_row_locks
  , cast(1 as sys.bit) as allow_page_locks
  , cast(0 as sys.bit) as has_filter
  , cast(null as sys.nvarchar) as filter_definition
  , cast(0 as sys.bit) as auto_created
  , cast(0 as int) as index_id
from pg_class t
inner join pg_namespace nsp on nsp.oid = t.relnamespace
left join sys.babelfish_namespace_ext ext on (nsp.nspname = ext.nspname and ext.dbid = sys.db_id())
left join sys.babelfish_partition_depend pd on
  (ext.orig_name = pd.schema_name COLLATE sys.database_default
   and CAST(t.relname AS sys.nvarchar(128)) = pd.table_name COLLATE sys.database_default and pd.dbid = sys.db_id())
left join sys.babelfish_partition_scheme ps on (ps.partition_scheme_name = pd.partition_scheme_name and ps.dbid = sys.db_id())
where (t.relkind = 'r' or t.relkind = 'p')
/* a table with a clustered index is not a heap */
and not exists (select 1 from pg_index ci where ci.indrelid = t.oid and sys.babelfish_index_is_clustered(ci.indexrelid))
and t.relispartition = false
-- filter to get all the objects that belong to sys or babelfish schemas
and (nsp.nspname = 'sys' or ext.nspname is not null)
and has_table_privilege(t.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER')
-- a table with a clustered columnstore index is not a heap
and not exists (
  select 1 from pg_index ci
  inner join pg_class cc on cc.oid = ci.indexrelid
  where ci.indrelid = t.oid and 'bbf_columnstore=clustered' = any(cc.reloptions)
)
order by object_id, type_desc;
GRANT SELECT ON sys.indexes TO PUBLIC;

CREATE OR REPLACE VIEW sys.index_columns
AS
WITH index_id_map AS MATERIALIZED (
  SELECT
    indexrelid,
    CASE
      WHEN c THEN 1
      ELSE 1+row_number() OVER(PARTITION BY indrelid, c ORDER BY indexrelid)
    END AS index_id
  FROM (SELECT indexrelid, indrelid, sys.babelfish_index_is_clustered(indexrelid) AS c FROM pg_index) t
)
SELECT
    CAST(i.indrelid AS INT) AS object_id,
    -- should match index_id of sys.indexes 
    CAST(imap.index_id AS INT) AS index_id,
    CAST(a.index_column_id AS INT) AS index_column_id,
    CAST(a.attnum AS INT) AS column_id,
    CAST(CASE
            WHEN a.index_column_id <= i.indnkeyatts THEN a.index_column_id
            ELSE 0
         END AS SYS.TINYINT) AS key_ordinal,
    CAST(0 AS SYS.TINYINT) AS partition_ordinal,
    CAST(CASE
            WHEN i.indoption[a.index_column_id-1] & 1 = 1 THEN 1
            ELSE 0 
        END AS SYS.BIT) AS is_descending_key,
    CAST((a.index_column_id > i.indnkeyatts) AS SYS.BIT) AS is_included_column
FROM
    pg_index i
    INNER JOIN index_id_map imap ON imap.indexrelid = i.indexrelid
    INNER JOIN pg_class c ON i.indrelid = c.oid and c.relispartition = false
    INNER JOIN pg_namespace nsp ON nsp.oid = c.relnamespace
    LEFT JOIN sys.babelfish_namespace_ext ext ON (nsp.nspname = ext.nspname AND ext.dbid = sys.db_id())
    LEFT JOIN unnest(i.indkey) WITH ORDINALITY AS a(attnum, index_column_id) ON true
WHERE
    has_table_privilege(c.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER') AND
    (nsp.nspname = 'sys' OR ext.nspname is not null) AND
    i.indislive AND
    -- emulated columnstore indexes have no real key columns
    NOT EXISTS (
        SELECT 1 FROM pg_class ic WHERE ic.oid = i.indexrelid AND
        ic.reloptions && ARRAY['bbf_columnstore=clustered', 'bbf_columnstore=nonclustered']
    )
UNION ALL
-- entries for index of partitioned table
SELECT
    CAST(i.indrelid AS INT) AS object_id,
    -- should match index_id of sys.indexes
    CAST(imap.index_id AS INT) AS index_id,
    CAST(ARRAY_LENGTH(i.indkey, 1) + 1 AS INT) AS index_column_id,
    CAST(a.attnum AS INT) AS column_id, 
    CAST(0 AS SYS.TINYINT) AS key_ordinal,
    CAST(a.ordinal_position AS SYS.TINYINT) AS partition_ordinal,
    CAST(0 AS SYS.BIT) AS is_descending_key,
    CAST(0 AS SYS.BIT) AS is_included_column
FROM
    pg_index i
    INNER JOIN index_id_map imap ON imap.indexrelid = i.indexrelid
    INNER JOIN pg_class tbl on tbl.oid = i.indrelid and tbl.relkind = 'p'
    INNER JOIN pg_namespace nsp on tbl.relnamespace = nsp.oid
    INNER JOIN sys.babelfish_namespace_ext ext on (nsp.nspname = ext.nspname and ext.dbid = sys.db_id())
    INNER JOIN pg_partitioned_table ppt ON ppt.partrelid = tbl.oid
    LEFT JOIN unnest(ppt.partattrs) WITH ORDINALITY AS a(attnum, ordinal_position) ON true
WHERE
    has_table_privilege(tbl.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER') AND
    i.indislive AND
    -- emulated columnstore indexes have no real key columns
    NOT EXISTS (
        SELECT 1 FROM pg_class ic WHERE ic.oid = i.indexrelid AND
        ic.reloptions && ARRAY['bbf_columnstore=clustered', 'bbf_columnstore=nonclustered']
    )
UNION ALL
-- Heap entries for partitioned table
SELECT
  CAST(t.oid as int) as object_id,
  -- a table with a clustered columnstore index is not a heap
  CAST(CASE WHEN EXISTS (
    SELECT 1 FROM pg_index ci INNER JOIN pg_class cc ON cc.oid = ci.indexrelid
    WHERE ci.indrelid = t.oid AND 'bbf_columnstore=clustered' = ANY(cc.reloptions)
  ) THEN 1 ELSE 0 END AS INT) AS index_id,
  CAST(a.ordinal_position AS INT) AS index_column_id,
  CAST(a.attnum AS INT) AS column_id,
  CAST(0 AS SYS.TINYINT) AS key_ordinal,
  CAST(a.ordinal_position AS SYS.TINYINT) AS partition_ordinal,
  CAST(0 AS SYS.BIT) AS is_descending_key,
  CAST(0 AS SYS.BIT) AS is_included_column
FROM 
    pg_class t
    INNER JOIN pg_namespace nsp on t.relnamespace = nsp.oid
    INNER JOIN sys.babelfish_namespace_ext ext on (nsp.nspname = ext.nspname and ext.dbid = sys.db_id())
    INNER JOIN pg_partitioned_table ppt ON ppt.partrelid = t.oid
    LEFT JOIN unnest(ppt.partattrs) WITH ORDINALITY AS a(attnum, ordinal_position) ON true
WHERE
    t.relkind = 'p'
    AND has_table_privilege(t.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER');
GRANT SELECT ON sys.index_columns TO PUBLIC;

CREATE OR REPLACE VIEW sys.partitions AS
with index_id_map as MATERIALIZED(
  select
    t.*,
    case
      when t.c then 1
      else 1+row_number() over(partition by t.indrelid, t.c order by t.indexrelid)
    end as index_id
  from (select pg_index.*, sys.babelfish_index_is_clustered(indexrelid) as c from pg_index) t
),
tt_internal as MATERIALIZED
(
  select * from sys.table_types_internal
)
-- entries for non-partitioned tables
SELECT
  CAST(t.oid as sys.BIGINT) as partition_id,
  CAST(t.oid as int) as object_id,
  CAST(0 as int) as index_id,
  CAST(1 as int) as partition_number,
  CAST(0 as sys.bigint) AS hobt_id,
  CAST(case when t.reltuples = -1 then 0 else t.reltuples end as sys.bigint) AS rows,
  CAST(0 as smallint) as filestream_filegroup_id,
  CAST(0 as sys.tinyint) as data_compression,
  CAST('NONE' as sys.nvarchar(60)) as data_compression_desc,
  CAST(0 as sys.bit) as xml_compression,
  CAST('OFF' as sys.varchar(3)) as xml_compression_desc
FROM pg_class t
INNER JOIN pg_namespace nsp on t.relnamespace = nsp.oid
INNER JOIN sys.babelfish_namespace_ext ext on (nsp.nspname = ext.nspname and ext.dbid = sys.db_id())
LEFT JOIN tt_internal tt on t.oid = tt.typrelid
WHERE tt.typrelid is null
AND t.relkind = 'r'
AND t.relispartition = false
AND has_table_privilege(t.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER')

UNION ALL
-- entries for non-partitioned indexes
SELECT
  CAST(idx.indexrelid as sys.BIGINT) as partition_id,
  CAST(idx.indrelid as int) as object_id,
  CAST(imap.index_id as int) as index_id,
  CAST(1 as int) as partition_number,
  CAST(0 as sys.bigint) AS hobt_id,
  CAST(case when t.reltuples = -1 then 0 else t.reltuples end as sys.bigint) AS rows,
  CAST(0 as smallint) as filestream_filegroup_id,
  CAST(0 as sys.tinyint) as data_compression,
  CAST('NONE' as sys.nvarchar(60)) as data_compression_desc,
  CAST(0 as sys.bit) as xml_compression,
  CAST('OFF' as sys.varchar(3)) as xml_compression_desc
FROM pg_index idx
INNER JOIN index_id_map imap on imap.indexrelid = idx.indexrelid
INNER JOIN pg_class t on t.oid = idx.indrelid and t.relkind = 'r' and t.relispartition = false
INNER JOIN pg_namespace nsp on t.relnamespace = nsp.oid
INNER JOIN sys.babelfish_namespace_ext ext on (nsp.nspname = ext.nspname and ext.dbid = sys.db_id())
where idx.indislive

UNION ALL
-- entries for partitions of partitioned tables
SELECT
  CAST(pgi.inhrelid as sys.BIGINT) as partition_id,
  CAST(pgi.inhparent as int) as object_id,
  CAST(0 as int) as index_id,
  CAST(row_number() over(partition by pgi.inhparent order by ctbl.relname) as int) as partition_number,
  CAST(0 as sys.bigint) AS hobt_id,
  CAST(case when ctbl.reltuples = -1 then 0 else ctbl.reltuples end as sys.bigint) AS rows,
  CAST(0 as smallint) as filestream_filegroup_id,
  CAST(0 as sys.tinyint) as data_compression,
  CAST('NONE' as sys.nvarchar(60)) as data_compression_desc,
  CAST(0 as sys.bit) as xml_compression,
  CAST('OFF' as sys.varchar(3)) as xml_compression_desc
FROM pg_inherits pgi
INNER JOIN pg_class ctbl on (ctbl.oid = pgi.inhrelid and ctbl.relkind = 'r' and ctbl.relispartition)
INNER JOIN pg_namespace nsp on ctbl.relnamespace = nsp.oid
INNER JOIN sys.babelfish_namespace_ext ext on (nsp.nspname = ext.nspname and ext.dbid = sys.db_id())
WHERE 
has_table_privilege(ctbl.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER')

UNION ALL
-- entries for partitions of partitioned indexes
SELECT
  CAST(pgi.inhrelid as sys.BIGINT) as partition_id,
  CAST(pidx.indrelid as int) as object_id,
  CAST(cidx.index_id as int) as index_id,
  CAST(row_number() over(partition by pgi.inhparent order by ctbl.relname) as int) as partition_number,
  CAST(0 as sys.bigint) AS hobt_id,
  CAST(case when ctbl.reltuples = -1 then 0 else ctbl.reltuples end as sys.bigint) AS rows,
  CAST(0 as smallint) as filestream_filegroup_id,
  CAST(0 as sys.tinyint) as data_compression,
  CAST('NONE' as sys.nvarchar(60)) as data_compression_desc,
  CAST(0 as sys.bit) as xml_compression,
  CAST('OFF' as sys.varchar(3)) as xml_compression_desc
FROM pg_inherits pgi
INNER JOIN index_id_map cidx on cidx.indexrelid = pgi.inhrelid
INNER JOIN index_id_map pidx on pidx.indexrelid = pgi.inhparent
INNER JOIN pg_class ctbl on (ctbl.oid = cidx.indrelid and ctbl.relkind = 'r' and ctbl.relispartition)
INNER JOIN pg_namespace nsp on ctbl.relnamespace = nsp.oid
INNER JOIN sys.babelfish_namespace_ext ext on (nsp.nspname = ext.nspname and ext.dbid = sys.db_id())
WHERE cidx.indislive;
GRANT SELECT ON sys.partitions TO PUBLIC;

CREATE OR REPLACE VIEW sys.sp_statistics_view AS
SELECT
CAST(t3."TABLE_CATALOG" AS sys.sysname) AS TABLE_QUALIFIER,
CAST(t3."TABLE_SCHEMA" AS sys.sysname) AS TABLE_OWNER,
CAST(t3."TABLE_NAME" AS sys.sysname) AS TABLE_NAME,
CAST(NULL AS smallint) AS NON_UNIQUE,
CAST(NULL AS sys.sysname) AS INDEX_QUALIFIER,
CAST(NULL AS sys.sysname) AS INDEX_NAME,
CAST(0 AS smallint) AS TYPE,
CAST(NULL AS smallint) AS SEQ_IN_INDEX,
CAST(NULL AS sys.sysname) AS COLUMN_NAME,
CAST(NULL AS sys.varchar(1)) AS COLLATION,
CAST(t1.reltuples AS int) AS CARDINALITY,
CAST(t1.relpages AS int) AS PAGES,
CAST(NULL AS sys.varchar(128)) AS FILTER_CONDITION
FROM pg_catalog.pg_class t1
    JOIN sys.schemas s1 ON s1.schema_id = t1.relnamespace
    JOIN information_schema_tsql.columns_internal t3 ON (t1.oid = t3."TABLE_OID")
    , generate_series(0,31) seq -- SQL server has max 32 columns per index
UNION
SELECT
CAST(t4."TABLE_CATALOG" AS sys.sysname) AS TABLE_QUALIFIER,
CAST(t4."TABLE_SCHEMA" AS sys.sysname) AS TABLE_OWNER,
CAST(t4."TABLE_NAME" AS sys.sysname) AS TABLE_NAME,
CASE
WHEN t5.indisunique = 't' THEN CAST(0 AS smallint)
ELSE CAST(1 AS smallint)
END AS NON_UNIQUE,
CAST(t1.relname AS sys.sysname) AS INDEX_QUALIFIER,
-- the index name created by CREATE INDEX is re-mapped, find it (by checking
-- the ones not in pg_constraint) and restoring it back before display
CAST(COALESCE((SELECT pg_catalog.string_agg(CASE WHEN option LIKE 'bbf_original_rel_name=%' THEN substring(option, 23) END, ',')
                    FROM unnest(t6.reloptions) AS option),
              CASE WHEN t8.oid > 0 THEN t6.relname
                   ELSE pg_catalog.SUBSTRING(t6.relname,1,LENGTH(t6.relname)-32-LENGTH(t1.relname)) END) AS sys.sysname) AS INDEX_NAME,
CASE
WHEN sys.babelfish_index_is_clustered(t5.indexrelid) THEN CAST(1 AS smallint)
ELSE CAST(3 AS smallint)
END AS TYPE,
CAST(seq + 1 AS smallint) AS SEQ_IN_INDEX,
CAST(t4."COLUMN_NAME" AS sys.sysname) AS COLUMN_NAME,
CAST('A' AS sys.varchar(1)) AS COLLATION,
CAST(t7.n_distinct AS int) AS CARDINALITY,
CAST(0 AS int) AS PAGES, --not supported
CAST(NULL AS sys.varchar(128)) AS FILTER_CONDITION
FROM pg_catalog.pg_class t1
    JOIN sys.schemas s1 ON s1.schema_id = t1.relnamespace
    JOIN pg_catalog.pg_roles t3 ON t1.relowner = t3.oid
    JOIN information_schema_tsql.columns_internal t4 ON (t1.oid = t4."TABLE_OID")
	JOIN (pg_catalog.pg_index t5 JOIN
		pg_catalog.pg_class t6 ON t5.indexrelid = t6.oid) ON t1.oid = t5.indrelid
	JOIN pg_catalog.pg_namespace nsp ON (t1.relnamespace = nsp.oid)
	LEFT JOIN pg_catalog.pg_stats t7 ON (t1.relname = t7.tablename AND t7.schemaname = nsp.nspname)
	LEFT JOIN pg_catalog.pg_constraint t8 ON t5.indexrelid = t8.conindid
    , generate_series(0,31) seq -- SQL server has max 32 columns per index
WHERE CAST(t4."ORDINAL_POSITION" AS smallint) = ANY (t5.indkey)
    AND CAST(t4."ORDINAL_POSITION" AS smallint) = t5.indkey[seq];
GRANT SELECT on sys.sp_statistics_view TO PUBLIC;

-- The catalog views that report index ids and column names read in one pass and call no
-- function for every index or column (a large database has thousands of each).
create or replace function sys.babelfish_collation_display_name_slow(IN collname pg_catalog.text)
returns pg_catalog.text
AS
$$
    select (select pg_catalog.string_agg(
            case when t ~ '^(bbf|sql|ci|cs|ai|as|bin|bin2|sc|ws|ks|kss|wss|utf8|cp[0-9]+|prc|xjis|vi)$'
                 then pg_catalog.upper(t) else pg_catalog.initcap(t) end, '_' order by ord)
         from pg_catalog.regexp_split_to_table(collname, '_') with ordinality as x(t, ord))
$$
LANGUAGE SQL IMMUTABLE STRICT PARALLEL SAFE;

/*
 * The names every Babelfish database actually uses are spelled out, so the
 * catalog views that call this once for every character column do not run the
 * general case (a split and an aggregate, about 15 microseconds a call).
 */
create or replace function sys.babelfish_collation_display_name(IN collname pg_catalog.text)
returns pg_catalog.text
AS
$$
    select case collname
      when 'bbf_unicode_cp1_ci_as' then 'BBF_Unicode_CP1_CI_AS'
      when 'bbf_unicode_cp1_ci_ai' then 'BBF_Unicode_CP1_CI_AI'
      when 'bbf_unicode_cp1_cs_as' then 'BBF_Unicode_CP1_CS_AS'
      when 'bbf_unicode_general_ci_as' then 'BBF_Unicode_General_CI_AS'
      when 'bbf_unicode_general_cs_as' then 'BBF_Unicode_General_CS_AS'
      when 'sql_latin1_general_cp1_ci_as' then 'SQL_Latin1_General_CP1_CI_AS'
      when 'sql_latin1_general_cp1_cs_as' then 'SQL_Latin1_General_CP1_CS_AS'
      when 'latin1_general_ci_as' then 'Latin1_General_CI_AS'
      when 'latin1_general_cs_as' then 'Latin1_General_CS_AS'
      when 'latin1_general_ci_ai' then 'Latin1_General_CI_AI'
      when 'latin1_general_bin2' then 'Latin1_General_BIN2'
      else sys.babelfish_collation_display_name_slow(collname)
    end
$$
LANGUAGE SQL IMMUTABLE PARALLEL SAFE;

CREATE OR REPLACE FUNCTION sys.columns_internal()
RETURNS TABLE (
    out_object_id int,
    out_name sys.sysname,
    out_column_id int,
    out_system_type_id int,
    out_user_type_id int,
    out_max_length smallint,
    out_precision sys.tinyint,
    out_scale sys.tinyint,
    out_collation_name sys.sysname,
    out_collation_id int,
    out_offset smallint,
    out_is_nullable sys.bit,
    out_is_ansi_padded sys.bit,
    out_is_rowguidcol sys.bit,
    out_is_identity sys.bit,
    out_is_computed sys.bit,
    out_is_filestream sys.bit,
    out_is_replicated sys.bit,
    out_is_non_sql_subscribed sys.bit,
    out_is_merge_published sys.bit,
    out_is_dts_replicated sys.bit,
    out_is_xml_document sys.bit,
    out_xml_collection_id int,
    out_default_object_id int,
    out_rule_object_id int,
    out_is_sparse sys.bit,
    out_is_column_set sys.bit,
    out_generated_always_type sys.tinyint,
    out_generated_always_type_desc sys.nvarchar(60),
    out_encryption_type int,
    out_encryption_type_desc sys.nvarchar(64),
    out_encryption_algorithm_name sys.sysname,
    out_column_encryption_key_id int,
    out_column_encryption_key_database_name sys.sysname,
    out_is_hidden sys.bit,
    out_is_masked sys.bit,
    out_graph_type int,
    out_graph_type_desc sys.nvarchar(60)
)
AS
$$
BEGIN
	RETURN QUERY
		SELECT CAST(c.oid AS int),
			CAST(CASE WHEN a.attoptions IS NULL THEN a.attname WHEN a.attoptions[1] LIKE 'bbf_original_name=%' THEN substring(a.attoptions[1], 19) ELSE COALESCE((SELECT pg_catalog.string_agg(CASE WHEN option LIKE 'bbf_original_name=%' THEN substring(option, 19) ELSE NULL END, ',')
                        FROM pg_catalog.unnest(a.attoptions) AS option), a.attname) END AS sys.sysname),
			CAST(a.attnum AS int),
			CASE 
			WHEN tsql_type_name IS NOT NULL OR t.typbasetype = 0 THEN
				-- either tsql or PG base type 
				CAST(a.atttypid AS int)
			ELSE 
				CAST(t.typbasetype AS int)
			END,
			CAST(a.atttypid AS int),
			CASE
			WHEN a.atttypmod != -1 THEN 
				sys.tsql_type_max_length_helper(coalesce(tsql_type_name, tsql_base_type_name), a.attlen, a.atttypmod)
			ELSE 
				sys.tsql_type_max_length_helper(coalesce(tsql_type_name, tsql_base_type_name), a.attlen, t.typtypmod)
			END,
			CASE
			WHEN a.atttypmod != -1 THEN 
				sys.tsql_type_precision_helper(coalesce(tsql_type_name, tsql_base_type_name), a.atttypmod)
			ELSE 
				sys.tsql_type_precision_helper(coalesce(tsql_type_name, tsql_base_type_name), t.typtypmod)
			END,
			CASE
			WHEN a.atttypmod != -1 THEN 
				sys.tsql_type_scale_helper(coalesce(tsql_type_name, tsql_base_type_name), a.atttypmod, false)
			ELSE 
				sys.tsql_type_scale_helper(coalesce(tsql_type_name, tsql_base_type_name), t.typtypmod, false)
			END,
			CAST(sys.babelfish_collation_display_name(coll.collname) AS sys.sysname),
			CAST(a.attcollation AS int),
			CAST(a.attnum AS smallint),
			CAST(case when a.attnotnull then 0 else 1 end AS sys.bit),
			CAST(t.typname in ('bpchar', 'nchar', 'binary') AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(a.attidentity <> ''::"char" AS sys.bit),
			CAST(a.attgenerated <> ''::"char" AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS int),
			CAST(coalesce(d.oid, 0) AS int),
			CAST(coalesce((select oid from pg_constraint where conrelid = t.oid
						and contype = 'c' and a.attnum = any(conkey) limit 1), 0) AS int),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.tinyint),
			CAST('NOT_APPLICABLE' AS sys.nvarchar(60)),
			CAST(null AS int),
			CAST(null AS sys.nvarchar(64)),
			CAST(null AS sys.sysname),
			CAST(null AS int),
			CAST(null AS sys.sysname),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(null AS int),
			CAST(null AS sys.nvarchar(60))
		FROM pg_attribute a
		INNER JOIN pg_class c ON c.oid = a.attrelid
		INNER JOIN pg_type t ON t.oid = a.atttypid
		INNER JOIN sys.schemas sch on c.relnamespace = sch.schema_id 
		INNER JOIN sys.pg_namespace_ext ext on sch.schema_id = ext.oid 
		LEFT JOIN pg_attrdef d ON c.oid = d.adrelid AND a.attnum = d.adnum
		LEFT JOIN pg_collation coll ON coll.oid = a.attcollation
		, sys.translate_pg_type_to_tsql(a.atttypid) AS tsql_type_name
		, sys.translate_pg_type_to_tsql(t.typbasetype) AS tsql_base_type_name
		WHERE NOT a.attisdropped
		AND a.attnum > 0
		-- r = ordinary table, i = index, S = sequence, t = TOAST table, v = view, m = materialized view, c = composite type, f = foreign table, p = partitioned table
		AND c.relkind IN ('r', 'v', 'm', 'f', 'p')
		AND c.relispartition = false
		AND has_column_privilege(a.attrelid, a.attname, 'SELECT,INSERT,UPDATE,REFERENCES')
		union all
		-- system tables information
		SELECT CAST(c.oid AS int),
			CAST(a.attname AS sys.sysname),
			CAST(a.attnum AS int),
			CASE 
			WHEN tsql_type_name IS NOT NULL OR t.typbasetype = 0 THEN
				-- either tsql or PG base type 
				CAST(a.atttypid AS int)
			ELSE 
				CAST(t.typbasetype AS int)
			END,
			CAST(a.atttypid AS int),
			CASE
			WHEN a.atttypmod != -1 THEN 
				sys.tsql_type_max_length_helper(coalesce(tsql_type_name, tsql_base_type_name), a.attlen, a.atttypmod)
			ELSE 
				sys.tsql_type_max_length_helper(coalesce(tsql_type_name, tsql_base_type_name), a.attlen, t.typtypmod)
			END,
			CASE
			WHEN a.atttypmod != -1 THEN 
				sys.tsql_type_precision_helper(coalesce(tsql_type_name, tsql_base_type_name), a.atttypmod)
			ELSE 
				sys.tsql_type_precision_helper(coalesce(tsql_type_name, tsql_base_type_name), t.typtypmod)
			END,
			CASE
			WHEN a.atttypmod != -1 THEN 
				sys.tsql_type_scale_helper(coalesce(tsql_type_name, tsql_base_type_name), a.atttypmod, false)
			ELSE 
				sys.tsql_type_scale_helper(coalesce(tsql_type_name, tsql_base_type_name), t.typtypmod, false)
			END,
			CAST(sys.babelfish_collation_display_name(coll.collname) AS sys.sysname),
			CAST(a.attcollation AS int),
			CAST(a.attnum AS smallint),
			CAST(case when a.attnotnull then 0 else 1 end AS sys.bit),
			CAST(t.typname in ('bpchar', 'nchar', 'binary') AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(a.attidentity <> ''::"char" AS sys.bit),
			CAST(a.attgenerated <> ''::"char" AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS int),
			CAST(coalesce(d.oid, 0) AS int),
			CAST(coalesce((select oid from pg_constraint where conrelid = t.oid
						and contype = 'c' and a.attnum = any(conkey) limit 1), 0) AS int),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.tinyint),
			CAST('NOT_APPLICABLE' AS sys.nvarchar(60)),
			CAST(null AS int),
			CAST(null AS sys.nvarchar(64)),
			CAST(null AS sys.sysname),
			CAST(null AS int),
			CAST(null AS sys.sysname),
			CAST(0 AS sys.bit),
			CAST(0 AS sys.bit),
			CAST(null AS int),
			CAST(null AS sys.nvarchar(60))
		FROM pg_attribute a
		INNER JOIN pg_class c ON c.oid = a.attrelid
		INNER JOIN pg_type t ON t.oid = a.atttypid
		INNER JOIN pg_namespace nsp ON (nsp.oid = c.relnamespace and nsp.nspname = 'sys')
		LEFT JOIN pg_attrdef d ON c.oid = d.adrelid AND a.attnum = d.adnum
		LEFT JOIN pg_collation coll ON coll.oid = a.attcollation
		, sys.translate_pg_type_to_tsql(a.atttypid) AS tsql_type_name
		, sys.translate_pg_type_to_tsql(t.typbasetype) AS tsql_base_type_name
		WHERE NOT a.attisdropped
		AND a.attnum > 0
		AND c.relkind = 'r'
		AND has_column_privilege(a.attrelid, a.attname, 'SELECT,INSERT,UPDATE,REFERENCES');
END;
$$
language plpgsql STABLE;

create or replace view sys.all_columns as
select CAST(c.oid as int) as object_id
  /* SQL Server keeps the case the column was created with; the original name is an attoption (bbf_original_name), Id must not come back as id */
  /* the original name is nearly always the first attoption, so the subquery is the slow path */
  , CAST(CASE WHEN a.attoptions IS NULL THEN a.attname WHEN a.attoptions[1] LIKE 'bbf_original_name=%' THEN substring(a.attoptions[1], 19) ELSE COALESCE((SELECT pg_catalog.string_agg(CASE WHEN option LIKE 'bbf_original_name=%' THEN substring(option, 19) ELSE NULL END, ',')
                        FROM pg_catalog.unnest(a.attoptions) AS option), a.attname) END as sys.sysname) as name
  , CAST(a.attnum as int) as column_id
  , CAST(t.oid as int) as system_type_id
  , CAST(t.oid as int) as user_type_id
  , CAST(sys.tsql_type_max_length_helper(coalesce(tsql_type_name, tsql_base_type_name), a.attlen, a.atttypmod) as smallint) as max_length
  , CAST(case
      when a.atttypmod != -1 then 
        sys.tsql_type_precision_helper(coalesce(tsql_type_name, tsql_base_type_name), a.atttypmod)
      else 
        sys.tsql_type_precision_helper(coalesce(tsql_type_name, tsql_base_type_name), t.typtypmod)
    end as sys.tinyint) as precision
  , CAST(case
      when a.atttypmod != -1 THEN 
        sys.tsql_type_scale_helper(coalesce(tsql_type_name, tsql_base_type_name), a.atttypmod, false)
      else 
        sys.tsql_type_scale_helper(coalesce(tsql_type_name, tsql_base_type_name), t.typtypmod, false)
    end as sys.tinyint) as scale
  , CAST(sys.babelfish_collation_display_name(coll.collname) as sys.sysname) as collation_name
  , case when a.attnotnull then CAST(0 as sys.bit) else CAST(1 as sys.bit) end as is_nullable
  , CAST(0 as sys.bit) as is_ansi_padded
  , CAST(0 as sys.bit) as is_rowguidcol
  , CAST(a.attidentity <> ''::"char" AS sys.bit) as is_identity
  , CAST(a.attgenerated <> ''::"char" AS sys.bit) as is_computed
  , CAST(0 as sys.bit) as is_filestream
  , CAST(0 as sys.bit) as is_replicated
  , CAST(0 as sys.bit) as is_non_sql_subscribed
  , CAST(0 as sys.bit) as is_merge_published
  , CAST(0 as sys.bit) as is_dts_replicated
  , CAST(0 as sys.bit) as is_xml_document
  , CAST(0 as int) as xml_collection_id
  , CAST(coalesce(d.oid, 0) as int) as default_object_id
  , CAST(coalesce((select oid from pg_constraint where conrelid = t.oid and contype = 'c' and a.attnum = any(conkey) limit 1), 0) as int) as rule_object_id
  , CAST(0 as sys.bit) as is_sparse
  , CAST(0 as sys.bit) as is_column_set
  , CAST(0 as sys.tinyint) as generated_always_type
  , CAST('NOT_APPLICABLE' as sys.nvarchar(60)) as generated_always_type_desc
from pg_attribute a
inner join pg_class c on c.oid = a.attrelid
inner join pg_type t on t.oid = a.atttypid
inner join pg_namespace s on s.oid = c.relnamespace
left join sys.babelfish_namespace_ext ext on (s.nspname = ext.nspname and ext.dbid = sys.db_id())
left join pg_attrdef d on c.oid = d.adrelid and a.attnum = d.adnum
left join pg_collation coll on coll.oid = a.attcollation
, sys.translate_pg_type_to_tsql(a.atttypid) AS tsql_type_name
, sys.translate_pg_type_to_tsql(t.typbasetype) AS tsql_base_type_name
where not a.attisdropped
and (s.nspname = 'sys' or ext.nspname is not null)
-- r = ordinary table, i = index, S = sequence, t = TOAST table, v = view, m = materialized view, c = composite type, f = foreign table, p = partitioned table
and c.relkind in ('r', 'v', 'm', 'f', 'p')
and c.relispartition = false
and has_column_privilege(quote_ident(s.nspname) ||'.'||quote_ident(c.relname), a.attname, 'SELECT,INSERT,UPDATE,REFERENCES')
and a.attnum > 0;
GRANT SELECT ON sys.all_columns TO PUBLIC;

/*
 * The clustered index of a table and the index ids (clustered 1, the others 2, 3, ...)
 * for every index, computed with window functions over pg_index so that a
 * filter on the table (indrelid) is pushed down into the windows and no
 * function is called per index.  The statement decides (CLUSTERED and
 * NONCLUSTERED are kept as the bbf_clustered storage parameter, 1 or 0).
 * Without either keyword a PRIMARY KEY is clustered, unless the table declares
 * another clustered index or has a clustered columnstore index; every other
 * index is not.  Only one explicitly clustered index of a table counts (the
 * lowest oid); a clustered columnstore index always does.
 */
CREATE OR REPLACE VIEW sys.babelfish_index_map AS
-- The inner window finds the explicitly clustered index of the table, the outer
-- one counts. Both have the same order, so there is one sort. Only an index that
-- says CLUSTERED or NONCLUSTERED (or is a columnstore index) is joined to pg_class.
SELECT t.*,
       CASE WHEN t.c THEN 1
            ELSE 1 + row_number() OVER w - sum(t.c::int) OVER w
       END AS index_id
FROM (
  SELECT i.*,
         CASE
           WHEN 'bbf_columnstore=clustered' = ANY(e.reloptions) THEN true
           WHEN 'bbf_clustered=1' = ANY(e.reloptions) THEN i.indexrelid::bigint = min(CASE WHEN e.reloptions && ARRAY['bbf_columnstore=clustered', 'bbf_clustered=1'] THEN i.indexrelid::bigint END) OVER v
           WHEN 'bbf_clustered=0' = ANY(e.reloptions) THEN false
           ELSE i.indisprimary AND min(CASE WHEN e.reloptions && ARRAY['bbf_columnstore=clustered', 'bbf_clustered=1'] THEN i.indexrelid::bigint END) OVER v IS NULL
         END AS c
  FROM pg_catalog.pg_index i
  LEFT JOIN pg_catalog.pg_class e ON e.oid = i.indexrelid AND e.reloptions && ARRAY['bbf_columnstore=clustered', 'bbf_clustered=1', 'bbf_clustered=0']
  WINDOW v AS (PARTITION BY i.indrelid ORDER BY i.indexrelid ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
) t
WINDOW w AS (PARTITION BY t.indrelid ORDER BY t.indexrelid);
GRANT SELECT ON sys.babelfish_index_map TO PUBLIC;

create or replace view sys.indexes as
-- Get all indexes from all system and user tables
-- Columns that need other catalogs have them in a subquery, which costs nothing when
-- the column is not asked for.
select
  cast(X.indrelid as int) as object_id
  , cast(
		coalesce(
			(select pg_catalog.string_agg(
				case
					when option like 'bbf_original_rel_name=%' then substring(option, 23 /* prefix length */)
					else null
				end, ',')
			from unnest(I.reloptions) as option),
			I.relname)
		AS sys.sysname) AS name
  -- emulated columnstore indexes are marked with the bbf_columnstore reloption
  , cast(case
      when 'bbf_columnstore=clustered' = any(I.reloptions) then 5
      when 'bbf_columnstore=nonclustered' = any(I.reloptions) then 6
      when X.index_id = 1 then 1
      else 2
    end as sys.tinyint) as type
  , cast(case
      when 'bbf_columnstore=clustered' = any(I.reloptions) then 'CLUSTERED COLUMNSTORE'
      when 'bbf_columnstore=nonclustered' = any(I.reloptions) then 'NONCLUSTERED COLUMNSTORE'
      when X.index_id = 1 then 'CLUSTERED'
      else 'NONCLUSTERED'
    end as sys.nvarchar(60)) as type_desc
  , cast(X.indisunique as sys.bit) as is_unique
  , cast(case when ptbl.relkind = 'p' then coalesce(
      (select ps.scheme_id from sys.babelfish_namespace_ext ext
       inner join pg_namespace nsp on nsp.nspname = ext.nspname
       inner join sys.babelfish_partition_depend pd on
         (ext.orig_name = pd.schema_name COLLATE sys.database_default
          and CAST(ptbl.relname AS sys.nvarchar(128)) = pd.table_name COLLATE sys.database_default and pd.dbid = sys.db_id())
       inner join sys.babelfish_partition_scheme ps on (ps.partition_scheme_name = pd.partition_scheme_name and ps.dbid = sys.db_id())
       where nsp.oid = I.relnamespace and ext.dbid = sys.db_id()), 1) else 1 end as int) as data_space_id
  , cast(0 as sys.bit) as ignore_dup_key
  , cast(X.indisprimary as sys.bit) as is_primary_key
  , cast(case when X.indisunique and exists (select 1 from pg_constraint const where const.conrelid = X.indrelid and const.conindid = X.indexrelid and const.contype = 'u')
      then 1 else 0 end as sys.bit) as is_unique_constraint
  , cast(0 as sys.tinyint) as fill_factor
  , cast(case
      when X.indpred is null then 0
      when 'bbf_columnstore=clustered' = any(I.reloptions) then 0
      when 'bbf_columnstore=nonclustered' = any(I.reloptions) then 0
      else 1
    end as sys.bit) as is_padded
  , cast(case when X.indisready then 0 else 1 end as sys.bit) as is_disabled
  , cast(0 as sys.bit) as is_hypothetical
  , cast(1 as sys.bit) as allow_row_locks
  , cast(1 as sys.bit) as allow_page_locks
  , cast(0 as sys.bit) as has_filter
  , cast(null as sys.nvarchar) as filter_definition
  , cast(0 as sys.bit) as auto_created
  , cast(case when 'bbf_columnstore=clustered' = any(I.reloptions) then 1 else X.index_id end as int) as index_id
from sys.babelfish_index_map X
inner join pg_class I on I.oid = X.indexrelid
inner join pg_class ptbl on ptbl.oid = X.indrelid and ptbl.relispartition = false
where 
-- index is active
X.indislive 
-- filter to get all the objects that belong to sys or babelfish schemas
and (I.relnamespace = (select oid from pg_namespace where nspname = 'sys') or I.relnamespace = any (array(select schema_id from sys.schemas)))

union all 
-- Create HEAP entries for each system and user table
select
  cast(t.oid as int) as object_id
  , cast(null as sys.sysname) as name
  , cast(0 as sys.tinyint) as type
  , cast('HEAP' as sys.nvarchar(60)) as type_desc
  , cast(0 as sys.bit) as is_unique
  , cast(case when t.relkind = 'p' then coalesce(
      (select ps.scheme_id from sys.babelfish_namespace_ext ext
       inner join pg_namespace nsp on nsp.nspname = ext.nspname
       inner join sys.babelfish_partition_depend pd on
         (ext.orig_name = pd.schema_name COLLATE sys.database_default
          and CAST(t.relname AS sys.nvarchar(128)) = pd.table_name COLLATE sys.database_default and pd.dbid = sys.db_id())
       inner join sys.babelfish_partition_scheme ps on (ps.partition_scheme_name = pd.partition_scheme_name and ps.dbid = sys.db_id())
       where nsp.oid = t.relnamespace and ext.dbid = sys.db_id()), 1) else 1 end as int) as data_space_id
  , cast(0 as sys.bit) as ignore_dup_key
  , cast(0 as sys.bit) as is_primary_key
  , cast(0 as sys.bit) as is_unique_constraint
  , cast(0 as sys.tinyint) as fill_factor
  , cast(0 as sys.bit) as is_padded
  , cast(0 as sys.bit) as is_disabled
  , cast(0 as sys.bit) as is_hypothetical
  , cast(1 as sys.bit) as allow_row_locks
  , cast(1 as sys.bit) as allow_page_locks
  , cast(0 as sys.bit) as has_filter
  , cast(null as sys.nvarchar) as filter_definition
  , cast(0 as sys.bit) as auto_created
  , cast(0 as int) as index_id
from pg_class t
where (t.relkind = 'r' or t.relkind = 'p')
/* a table with a clustered index is not a heap, a clustered columnstore index is one
   (one that says so, or a primary key that does not say NONCLUSTERED: the same
   as c in sys.babelfish_index_map, which would number all indexes for this) */
and NOT EXISTS (SELECT 1 FROM pg_catalog.pg_index ci
    INNER JOIN pg_catalog.pg_class cc ON cc.oid = ci.indexrelid
    WHERE ci.indrelid = t.oid AND (cc.reloptions && ARRAY['bbf_columnstore=clustered', 'bbf_clustered=1']
      OR (ci.indisprimary AND NOT COALESCE(cc.reloptions && ARRAY['bbf_clustered=0'], false))))
and t.relispartition = false
-- filter to get all the objects that belong to sys or babelfish schemas
and (t.relnamespace = (select oid from pg_namespace where nspname = 'sys') or t.relnamespace = any (array(select schema_id from sys.schemas)))
and has_table_privilege(t.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER')
order by object_id, type_desc;
GRANT SELECT ON sys.indexes TO PUBLIC;

CREATE OR REPLACE VIEW sys.index_columns
AS
SELECT
    CAST(i.indrelid AS INT) AS object_id,
    -- should match index_id of sys.indexes 
    CAST(i.index_id AS INT) AS index_id,
    CAST(a.index_column_id AS INT) AS index_column_id,
    CAST(a.attnum AS INT) AS column_id,
    CAST(CASE
            WHEN a.index_column_id <= i.indnkeyatts THEN a.index_column_id
            ELSE 0
         END AS SYS.TINYINT) AS key_ordinal,
    CAST(0 AS SYS.TINYINT) AS partition_ordinal,
    CAST(CASE
            WHEN i.indoption[a.index_column_id-1] & 1 = 1 THEN 1
            ELSE 0 
        END AS SYS.BIT) AS is_descending_key,
    CAST((a.index_column_id > i.indnkeyatts) AS SYS.BIT) AS is_included_column
FROM
    sys.babelfish_index_map i
    INNER JOIN pg_class c ON i.indrelid = c.oid and c.relispartition = false
    LEFT JOIN unnest(i.indkey) WITH ORDINALITY AS a(attnum, index_column_id) ON true
WHERE
    has_table_privilege(c.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER') AND
    (c.relnamespace = (SELECT oid FROM pg_namespace WHERE nspname = 'sys') OR c.relnamespace = ANY (ARRAY(SELECT schema_id FROM sys.schemas))) AND
    i.indislive AND
    -- emulated columnstore indexes have no real key columns
    NOT EXISTS (
        SELECT 1 FROM pg_class ic WHERE ic.oid = i.indexrelid AND
        ic.reloptions && ARRAY['bbf_columnstore=clustered', 'bbf_columnstore=nonclustered']
    )
UNION ALL
-- entries for index of partitioned table
SELECT
    CAST(i.indrelid AS INT) AS object_id,
    -- should match index_id of sys.indexes
    CAST(i.index_id AS INT) AS index_id,
    CAST(ARRAY_LENGTH(i.indkey, 1) + 1 AS INT) AS index_column_id,
    CAST(a.attnum AS INT) AS column_id, 
    CAST(0 AS SYS.TINYINT) AS key_ordinal,
    CAST(a.ordinal_position AS SYS.TINYINT) AS partition_ordinal,
    CAST(0 AS SYS.BIT) AS is_descending_key,
    CAST(0 AS SYS.BIT) AS is_included_column
FROM
    sys.babelfish_index_map i
    INNER JOIN pg_class tbl on tbl.oid = i.indrelid and tbl.relkind = 'p'
    INNER JOIN pg_partitioned_table ppt ON ppt.partrelid = tbl.oid
    LEFT JOIN unnest(ppt.partattrs) WITH ORDINALITY AS a(attnum, ordinal_position) ON true
WHERE
    has_table_privilege(tbl.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER') AND
    tbl.relnamespace = ANY (ARRAY(SELECT schema_id FROM sys.schemas)) AND
    -- an array, because that filter goes into the map: only the indexes of these tables are numbered
    i.indrelid = ANY (ARRAY(SELECT partrelid FROM pg_partitioned_table)) AND
    i.indislive AND
    -- emulated columnstore indexes have no real key columns
    NOT EXISTS (
        SELECT 1 FROM pg_class ic WHERE ic.oid = i.indexrelid AND
        ic.reloptions && ARRAY['bbf_columnstore=clustered', 'bbf_columnstore=nonclustered']
    )
UNION ALL
-- Heap entries for partitioned table
SELECT
  CAST(t.oid as int) as object_id,
  -- a table with a clustered columnstore index is not a heap
  CAST(CASE WHEN EXISTS (
    SELECT 1 FROM pg_index ci INNER JOIN pg_class cc ON cc.oid = ci.indexrelid
    WHERE ci.indrelid = t.oid AND 'bbf_columnstore=clustered' = ANY(cc.reloptions)
  ) THEN 1 ELSE 0 END AS INT) AS index_id,
  CAST(a.ordinal_position AS INT) AS index_column_id,
  CAST(a.attnum AS INT) AS column_id,
  CAST(0 AS SYS.TINYINT) AS key_ordinal,
  CAST(a.ordinal_position AS SYS.TINYINT) AS partition_ordinal,
  CAST(0 AS SYS.BIT) AS is_descending_key,
  CAST(0 AS SYS.BIT) AS is_included_column
FROM 
    pg_class t
    INNER JOIN pg_partitioned_table ppt ON ppt.partrelid = t.oid
    LEFT JOIN unnest(ppt.partattrs) WITH ORDINALITY AS a(attnum, ordinal_position) ON true
WHERE
    t.relkind = 'p'
    AND t.relnamespace = ANY (ARRAY(SELECT schema_id FROM sys.schemas))
    AND has_table_privilege(t.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER');
GRANT SELECT ON sys.index_columns TO PUBLIC;

create or replace view sys.columns AS
/*
 * One SELECT for the tables and views of this database and for the tables of
 * sys, without a function around it: so a filter on object_id, or a join on
 * it, reaches the indexes of pg_attribute and pg_class, and the columns of the
 * view that a query does not ask for are not computed.
 * sys.columns_internal() gives the same rows for the views that need more.
 *
 * Few relations are joined on purpose, the rest is in subqueries: above
 * join_collapse_limit (8) relations the planner keeps the order of the query,
 * and a query that joins this view to others would compute it in full first.
 */
select CAST(c.oid AS int) as object_id
  , CAST(CASE WHEN a.attoptions IS NULL OR c.relnamespace = (SELECT oid FROM pg_catalog.pg_namespace WHERE nspname = 'sys') THEN a.attname WHEN a.attoptions[1] LIKE 'bbf_original_name=%' THEN substring(a.attoptions[1], 19)
         ELSE COALESCE((SELECT pg_catalog.string_agg(CASE WHEN option LIKE 'bbf_original_name=%' THEN substring(option, 19) ELSE NULL END, ',')
                        FROM pg_catalog.unnest(a.attoptions) AS option), a.attname) END AS sys.sysname) as name
  , CAST(a.attnum AS int) as column_id
  -- either tsql or PG base type
  , CASE WHEN t.typbasetype = 0 OR sys.translate_pg_type_to_tsql(a.atttypid) IS NOT NULL THEN CAST(a.atttypid AS int) ELSE CAST(t.typbasetype AS int) END as system_type_id
  , CAST(a.atttypid AS int) as user_type_id
  , sys.tsql_type_max_length_helper(coalesce(sys.translate_pg_type_to_tsql(a.atttypid), sys.translate_pg_type_to_tsql(t.typbasetype)), a.attlen,
        CASE WHEN a.atttypmod != -1 THEN a.atttypmod ELSE t.typtypmod END) as max_length
  , sys.tsql_type_precision_helper(coalesce(sys.translate_pg_type_to_tsql(a.atttypid), sys.translate_pg_type_to_tsql(t.typbasetype)),
        CASE WHEN a.atttypmod != -1 THEN a.atttypmod ELSE t.typtypmod END) as precision
  , sys.tsql_type_scale_helper(coalesce(sys.translate_pg_type_to_tsql(a.atttypid), sys.translate_pg_type_to_tsql(t.typbasetype)),
        CASE WHEN a.atttypmod != -1 THEN a.atttypmod ELSE t.typtypmod END, false) as scale
  , CAST((SELECT sys.babelfish_collation_display_name(coll.collname) FROM pg_catalog.pg_collation coll WHERE coll.oid = a.attcollation) AS sys.sysname) as collation_name
  , CAST(case when a.attnotnull then 0 else 1 end AS sys.bit) as is_nullable
  , CAST(t.typname in ('bpchar', 'nchar', 'binary') AS sys.bit) as is_ansi_padded
  , CAST(0 AS sys.bit) as is_rowguidcol
  , CAST(a.attidentity <> ''::"char" AS sys.bit) as is_identity
  , CAST(a.attgenerated <> ''::"char" AS sys.bit) as is_computed
  , CAST(0 AS sys.bit) as is_filestream
  , CAST(0 AS sys.bit) as is_replicated
  , CAST(0 AS sys.bit) as is_non_sql_subscribed
  , CAST(0 AS sys.bit) as is_merge_published
  , CAST(0 AS sys.bit) as is_dts_replicated
  , CAST(0 AS sys.bit) as is_xml_document
  , CAST(0 AS int) as xml_collection_id
  , CAST(coalesce(d.oid, 0) AS int) as default_object_id
  , CAST(coalesce((select oid from pg_constraint where conrelid = t.oid
        and contype = 'c' and a.attnum = any(conkey) limit 1), 0) AS int) as rule_object_id
  , CAST(0 AS sys.bit) as is_sparse
  , CAST(0 AS sys.bit) as is_column_set
  , CAST(0 AS sys.tinyint) as generated_always_type
  , CAST('NOT_APPLICABLE' AS sys.nvarchar) as generated_always_type_desc
  , CAST(null AS int) as encryption_type
  , CAST(null AS sys.nvarchar) as encryption_type_desc
  , CAST(null AS sys.sysname) as encryption_algorithm_name
  , CAST(null AS int) as column_encryption_key_id
  , CAST(null AS sys.sysname) as column_encryption_key_database_name
  , CAST(0 AS sys.bit) as is_hidden
  , CAST(0 AS sys.bit) as is_masked
  , CAST(null AS int) as graph_type
  , CAST(null AS sys.nvarchar) as graph_type_desc
FROM pg_attribute a
INNER JOIN pg_class c ON c.oid = a.attrelid
INNER JOIN pg_type t ON t.oid = a.atttypid
LEFT JOIN pg_attrdef d ON (d.adrelid = a.attrelid AND d.adnum = a.attnum)
WHERE NOT a.attisdropped
AND a.attnum > 0
-- r = ordinary table, v = view, m = materialized view, f = foreign table, p = partitioned table
AND ((c.relkind IN ('r', 'v', 'm', 'f', 'p') AND c.relispartition = false AND c.relnamespace = ANY (ARRAY(SELECT schema_id FROM sys.schemas)))
  OR (c.relkind = 'r' AND c.relnamespace = (SELECT oid FROM pg_catalog.pg_namespace WHERE nspname = 'sys')))
-- of c and not of a: so it is asked after the join, and not for the columns of each index
AND has_column_privilege(c.oid, a.attname, 'SELECT,INSERT,UPDATE,REFERENCES');
GRANT SELECT ON sys.columns TO PUBLIC;

create or replace view sys.types As
/*
 * One SELECT for the system types and the types of this database, so that a
 * join on user_type_id reaches the index on pg_type.  ti is NULL for a type of
 * the user: an alias (a domain) or a table type.
 */
select
  CAST(CASE WHEN ti.tsql_type_name IS NULL THEN t.typname ELSE ti.tsql_type_name END as sys.sysname) as name
  , cast(CASE WHEN ti.tsql_type_name IS NULL THEN t.typbasetype ELSE t.oid END as int) as system_type_id
  , cast(t.oid as int) as user_type_id
  , cast(t.typnamespace as int) as schema_id
  , cast(NULL as INT) as principal_id
  , CASE WHEN ti.tsql_type_name IS NOT NULL THEN sys.tsql_type_max_length_helper(ti.tsql_type_name, t.typlen, t.typtypmod, true)
         WHEN t.typtype = 'c' THEN -1::smallint
         ELSE sys.tsql_type_max_length_helper(sys.translate_pg_type_to_tsql(t.typbasetype), t.typlen, t.typtypmod) END as max_length
  , CASE WHEN ti.tsql_type_name IS NOT NULL THEN sys.tsql_type_precision_helper(ti.tsql_type_name, t.typtypmod)
         WHEN t.typtype = 'c' THEN 0::sys.tinyint
         ELSE sys.tsql_type_precision_helper(sys.translate_pg_type_to_tsql(t.typbasetype), t.typtypmod) END as precision
  , CASE WHEN ti.tsql_type_name IS NOT NULL THEN sys.tsql_type_scale_helper(ti.tsql_type_name, t.typtypmod, false)
         WHEN t.typtype = 'c' THEN 0::sys.tinyint
         ELSE sys.tsql_type_scale_helper(sys.translate_pg_type_to_tsql(t.typbasetype), t.typtypmod, false) END as scale
  , CASE
    WHEN t.typcollation = 0 THEN CAST(NULL as sys.sysname)
    ELSE CAST((SELECT default_collation FROM sys.babelfish_sysdatabases WHERE name = sys.db_name() COLLATE "C") as sys.sysname)
    END as collation_name
  , case when t.typnotnull OR (ti.tsql_type_name IS NULL AND t.typtype = 'c') then cast(0 as sys.bit) else cast(1 as sys.bit) end as is_nullable
  -- CREATE TYPE ... FROM is implemented as CREATE DOMAIN in babel
  , CAST(CASE WHEN ti.tsql_type_name IS NULL THEN 1 ELSE 0 END as sys.bit) as is_user_defined
  , CASE COALESCE(ti.tsql_type_name, sys.translate_pg_type_to_tsql(t.typbasetype))
    -- CLR UDT have is_assembly_type = 1
    WHEN 'geometry' THEN CAST(1 as sys.bit)
    WHEN 'geography' THEN CAST(1 as sys.bit)
    ELSE  CAST(0 as sys.bit)
    END as is_assembly_type
  , CAST(0 as int) as default_object_id
  , CAST(0 as int) as rule_object_id
  , CAST(ti.tsql_type_name IS NULL AND t.typtype = 'c' AS sys.bit) as is_table_type
from pg_type t
left join (
    select distinct pg_typname as pg_type_name, tsql_typname as tsql_type_name
    from sys.babelfish_typecode_list()
) ti on t.typname = ti.pg_type_name
where
  (ti.tsql_type_name IS NOT NULL AND t.typnamespace = ANY (ARRAY(SELECT oid FROM pg_catalog.pg_namespace WHERE nspname IN ('pg_catalog', 'sys'))) AND pg_type_is_visible(t.oid))
  or
  (ti.tsql_type_name IS NULL AND t.typnamespace = ANY (ARRAY(SELECT schema_id FROM sys.schemas))
   and
   (
    -- show all user defined datatypes created under babelfish database except table types
    t.typtype = 'd'
    or
    -- only for table types, see sys.table_types_internal
    (t.typtype = 'c' AND EXISTS (SELECT 1 FROM pg_catalog.pg_depend dep INNER JOIN pg_catalog.pg_class pc ON pc.oid = dep.objid
                                 WHERE dep.classid = 'pg_catalog.pg_class'::pg_catalog.regclass AND dep.objid = t.typrelid AND dep.deptype = 'i' AND pc.relkind = 'r'))
   ));
GRANT SELECT ON sys.types TO PUBLIC;

-- The number of rows of a table as exactly as it is known without reading it, see
-- src/relation_stats.c. Parallel restricted: the changes of this session that the
-- statistics do not have yet are known to this process only.
CREATE OR REPLACE FUNCTION sys.babelfish_table_rows(IN relid pg_catalog.oid)
RETURNS pg_catalog.int8
AS 'babelfishpg_tsql', 'babelfish_table_rows'
LANGUAGE C STABLE STRICT PARALLEL RESTRICTED;
GRANT EXECUTE ON FUNCTION sys.babelfish_table_rows(pg_catalog.oid) TO PUBLIC;

-- Pages of a row of sys.partitions. kind: 1 in row data, 2 in row used, 3 in row reserved, 4 LOB used, 5 LOB reserved.
CREATE OR REPLACE FUNCTION sys.babelfish_partition_pages(IN partition_id pg_catalog.int8, IN index_id pg_catalog.int4, IN kind pg_catalog.int4)
RETURNS pg_catalog.int8
AS 'babelfishpg_tsql', 'babelfish_partition_pages'
LANGUAGE C STABLE STRICT PARALLEL RESTRICTED;
GRANT EXECUTE ON FUNCTION sys.babelfish_partition_pages(pg_catalog.int8, pg_catalog.int4, pg_catalog.int4) TO PUBLIC;

CREATE OR REPLACE VIEW sys.partitions AS
-- No CTE in this view: with one, the planner computes all columns, and the row counts
-- are not free.
-- entries for non-partitioned tables
SELECT
  CAST(t.oid as sys.BIGINT) as partition_id,
  CAST(t.oid as int) as object_id,
  CAST(0 as int) as index_id,
  CAST(1 as int) as partition_number,
  CAST(t.oid as sys.bigint) AS hobt_id,
  CAST(sys.babelfish_table_rows(t.oid) as sys.bigint) AS rows,
  CAST(0 as smallint) as filestream_filegroup_id,
  CAST(0 as sys.tinyint) as data_compression,
  CAST('NONE' as sys.nvarchar(60)) as data_compression_desc,
  CAST(0 as sys.bit) as xml_compression,
  CAST('OFF' as sys.varchar(3)) as xml_compression_desc
FROM pg_class t
WHERE t.relnamespace = ANY (ARRAY(SELECT schema_id FROM sys.schemas))
AND t.relkind = 'r'
AND t.relispartition = false
AND has_table_privilege(t.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER')
-- not a table type, see sys.table_types_internal
AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_depend dep WHERE dep.classid = 'pg_catalog.pg_class'::pg_catalog.regclass AND dep.objid = t.oid AND dep.deptype = 'i')
/* a table with a clustered index is not a heap: its rows are those of index 1
   (one that says so, or a primary key that does not say NONCLUSTERED: the same
   as c in sys.babelfish_index_map, which would number all indexes for this) */
AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_index ci
    INNER JOIN pg_catalog.pg_class cc ON cc.oid = ci.indexrelid
    WHERE ci.indrelid = t.oid AND (cc.reloptions && ARRAY['bbf_columnstore=clustered', 'bbf_clustered=1']
      OR (ci.indisprimary AND NOT COALESCE(cc.reloptions && ARRAY['bbf_clustered=0'], false))))

UNION ALL
-- entries for non-partitioned indexes
SELECT
  CAST(idx.indexrelid as sys.BIGINT) as partition_id,
  CAST(idx.indrelid as int) as object_id,
  CAST(idx.index_id as int) as index_id,
  CAST(1 as int) as partition_number,
  CAST(idx.indexrelid as sys.bigint) AS hobt_id,
  CAST(sys.babelfish_table_rows(t.oid) as sys.bigint) AS rows,
  CAST(0 as smallint) as filestream_filegroup_id,
  CAST(0 as sys.tinyint) as data_compression,
  CAST('NONE' as sys.nvarchar(60)) as data_compression_desc,
  CAST(0 as sys.bit) as xml_compression,
  CAST('OFF' as sys.varchar(3)) as xml_compression_desc
FROM sys.babelfish_index_map idx
INNER JOIN pg_class t on t.oid = idx.indrelid and t.relkind = 'r' and t.relispartition = false
where idx.indislive
AND t.relnamespace = ANY (ARRAY(SELECT schema_id FROM sys.schemas))

UNION ALL
-- entries for partitions of partitioned tables
SELECT
  CAST(pgi.inhrelid as sys.BIGINT) as partition_id,
  CAST(pgi.inhparent as int) as object_id,
  CAST(0 as int) as index_id,
  CAST(row_number() over(partition by pgi.inhparent order by ctbl.relname) as int) as partition_number,
  CAST(pgi.inhrelid as sys.bigint) AS hobt_id,
  CAST(sys.babelfish_table_rows(ctbl.oid) as sys.bigint) AS rows,
  CAST(0 as smallint) as filestream_filegroup_id,
  CAST(0 as sys.tinyint) as data_compression,
  CAST('NONE' as sys.nvarchar(60)) as data_compression_desc,
  CAST(0 as sys.bit) as xml_compression,
  CAST('OFF' as sys.varchar(3)) as xml_compression_desc
FROM pg_inherits pgi
INNER JOIN pg_class ctbl on (ctbl.oid = pgi.inhrelid and ctbl.relkind = 'r' and ctbl.relispartition)
WHERE ctbl.relnamespace = ANY (ARRAY(SELECT schema_id FROM sys.schemas))
AND has_table_privilege(ctbl.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER')
AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_index ci
    INNER JOIN pg_catalog.pg_class cc ON cc.oid = ci.indexrelid
    WHERE ci.indrelid = pgi.inhparent AND (cc.reloptions && ARRAY['bbf_columnstore=clustered', 'bbf_clustered=1']
      OR (ci.indisprimary AND NOT COALESCE(cc.reloptions && ARRAY['bbf_clustered=0'], false))))

UNION ALL
-- entries for partitions of partitioned indexes
SELECT
  CAST(pgi.inhrelid as sys.BIGINT) as partition_id,
  CAST(pidx.indrelid as int) as object_id,
  CAST(pidx.index_id as int) as index_id,
  CAST(row_number() over(partition by pgi.inhparent order by ctbl.relname) as int) as partition_number,
  CAST(pgi.inhrelid as sys.bigint) AS hobt_id,
  CAST(sys.babelfish_table_rows(ctbl.oid) as sys.bigint) AS rows,
  CAST(0 as smallint) as filestream_filegroup_id,
  CAST(0 as sys.tinyint) as data_compression,
  CAST('NONE' as sys.nvarchar(60)) as data_compression_desc,
  CAST(0 as sys.bit) as xml_compression,
  CAST('OFF' as sys.varchar(3)) as xml_compression_desc
FROM pg_inherits pgi
INNER JOIN pg_index cidx on cidx.indexrelid = pgi.inhrelid
INNER JOIN sys.babelfish_index_map pidx on pidx.indexrelid = pgi.inhparent
INNER JOIN pg_class ctbl on (ctbl.oid = cidx.indrelid and ctbl.relkind = 'r' and ctbl.relispartition)
WHERE cidx.indislive
AND ctbl.relnamespace = ANY (ARRAY(SELECT schema_id FROM sys.schemas))
/* an array, because that filter goes into the map: only the indexes of these tables are numbered */
AND pidx.indrelid = ANY (ARRAY(SELECT partrelid FROM pg_catalog.pg_partitioned_table));
GRANT SELECT ON sys.partitions TO PUBLIC;

/*
 * One row for each row of sys.partitions, with the same ids. A page count looks at
 * the files of the table, so each column is computed on its own, and not at all if
 * nobody asks for it. PostgreSQL has no row overflow pages: a value that does not fit
 * into the row is in the TOAST table, which is counted as LOB.
 */
CREATE OR REPLACE VIEW sys.dm_db_partition_stats AS
SELECT
  CAST(p.partition_id AS sys.BIGINT) AS partition_id,
  CAST(p.object_id AS INT) AS object_id,
  CAST(p.index_id AS INT) AS index_id,
  CAST(p.partition_number AS INT) AS partition_number,
  CAST(sys.babelfish_partition_pages(p.partition_id, p.index_id, 1) AS sys.BIGINT) AS in_row_data_page_count,
  CAST(sys.babelfish_partition_pages(p.partition_id, p.index_id, 2) AS sys.BIGINT) AS in_row_used_page_count,
  CAST(sys.babelfish_partition_pages(p.partition_id, p.index_id, 3) AS sys.BIGINT) AS in_row_reserved_page_count,
  CAST(sys.babelfish_partition_pages(p.partition_id, p.index_id, 4) AS sys.BIGINT) AS lob_used_page_count,
  CAST(sys.babelfish_partition_pages(p.partition_id, p.index_id, 5) AS sys.BIGINT) AS lob_reserved_page_count,
  CAST(0 AS sys.BIGINT) AS row_overflow_used_page_count,
  CAST(0 AS sys.BIGINT) AS row_overflow_reserved_page_count,
  CAST(sys.babelfish_partition_pages(p.partition_id, p.index_id, 2) + sys.babelfish_partition_pages(p.partition_id, p.index_id, 4) AS sys.BIGINT) AS used_page_count,
  CAST(sys.babelfish_partition_pages(p.partition_id, p.index_id, 3) + sys.babelfish_partition_pages(p.partition_id, p.index_id, 5) AS sys.BIGINT) AS reserved_page_count,
  CAST(p.rows AS sys.BIGINT) AS row_count
FROM sys.partitions p
-- SQL Server refuses the view to a user without VIEW DATABASE STATE. That cannot be granted here, so
-- each user sees the tables they have a right on.
WHERE has_table_privilege(CAST(p.object_id AS oid), 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER');
GRANT SELECT ON sys.dm_db_partition_stats TO PUBLIC;

/*
 * The allocation units of each row of sys.partitions: 1, IN_ROW_DATA, always, and
 * 2, LOB_DATA, for a table that has a TOAST table. container_id is the partition_id.
 */
CREATE OR REPLACE VIEW sys.allocation_units AS
SELECT
  CAST(p.partition_id * 4 + k.type AS sys.BIGINT) AS allocation_unit_id,
  CAST(k.type AS sys.TINYINT) AS type,
  CAST(k.type_desc AS sys.NVARCHAR(60)) AS type_desc,
  CAST(p.partition_id AS sys.BIGINT) AS container_id,
  CAST(1 AS INT) AS data_space_id,
  CAST(sys.babelfish_partition_pages(p.partition_id, p.index_id, CASE k.type WHEN 1 THEN 3 ELSE 5 END) AS sys.BIGINT) AS total_pages,
  CAST(sys.babelfish_partition_pages(p.partition_id, p.index_id, CASE k.type WHEN 1 THEN 2 ELSE 4 END) AS sys.BIGINT) AS used_pages,
  CAST(CASE k.type WHEN 1 THEN sys.babelfish_partition_pages(p.partition_id, p.index_id, 1) ELSE 0 END AS sys.BIGINT) AS data_pages
FROM sys.partitions p
CROSS JOIN (VALUES (1, 'IN_ROW_DATA'), (2, 'LOB_DATA')) AS k(type, type_desc)
WHERE k.type = 1 OR sys.babelfish_partition_pages(p.partition_id, p.index_id, 5) > 0;
GRANT SELECT ON sys.allocation_units TO PUBLIC;

create or replace view  sys.sysindexes as
select
  i.object_id::integer as id
  , null::integer as status
  , null::binary(6) as first
  , i.index_id::smallint as indid
  , null::binary(6) as root
  , 0::smallint as minlen
  , 1::smallint as keycnt
  , null::smallint as groupid
  , CAST(coalesce(s.data_pages, 0) as int) as dpages
  , CAST(coalesce(case when i.index_id < 2 then a.reserved_pages else s.reserved_pages end, 0) as int) as reserved
  , CAST(coalesce(case when i.index_id < 2 then a.used_pages else s.used_pages end, 0) as int) as used
  , CAST(coalesce(sys.babelfish_table_rows(CAST(i.object_id as oid)), 0) as bigint) as rowcnt
  , 0 as rowmodctr
  , 0 as reserved3
  , 0 as reserved4
  , 0::smallint as xmaxlen
  , null::smallint as maxirow
  , 90::sys.tinyint as "OrigFillFactor"
  , 0::sys.tinyint as "StatVersion"
  , 0 as reserved2
  , null::binary(6) as "FirstIAM"
  , 0::smallint as impid
  , 0::smallint as lockflags
  , 0 as pgmodctr
  , null::sys.varbinary(816) as keys
  , i.name::sys.sysname as name
  , null::sys.image as statblob
  , 0 as maxlen
  , CAST(least(coalesce(sys.babelfish_table_rows(CAST(i.object_id as oid)), 0), 2147483647) as int) as rows
from sys.indexes i
-- Grouped by the keys, so the joins are left out when no page count is asked for. The
-- keys are oids because ids are compared as oid. The pages of LOB data are not in this
-- view. In the row of the table (indid 0 or 1), reserved and used are those of the table
-- and of all its indexes.
left join (
  select cast(object_id as oid) as relid, index_id, sum(in_row_data_page_count) as data_pages, sum(in_row_used_page_count) as used_pages, sum(in_row_reserved_page_count) as reserved_pages
  from sys.dm_db_partition_stats group by 1, 2
) s on s.relid = cast(i.object_id as oid) and s.index_id = i.index_id
left join (
  select cast(object_id as oid) as relid, sum(in_row_used_page_count) as used_pages, sum(in_row_reserved_page_count) as reserved_pages
  from sys.dm_db_partition_stats group by 1
) a on a.relid = cast(i.object_id as oid);
GRANT SELECT ON sys.sysindexes TO PUBLIC;

CREATE OR REPLACE VIEW sys.sp_statistics_view AS
SELECT
CAST(t3."TABLE_CATALOG" AS sys.sysname) AS TABLE_QUALIFIER,
CAST(t3."TABLE_SCHEMA" AS sys.sysname) AS TABLE_OWNER,
CAST(t3."TABLE_NAME" AS sys.sysname) AS TABLE_NAME,
CAST(NULL AS smallint) AS NON_UNIQUE,
CAST(NULL AS sys.sysname) AS INDEX_QUALIFIER,
CAST(NULL AS sys.sysname) AS INDEX_NAME,
CAST(0 AS smallint) AS TYPE,
CAST(NULL AS smallint) AS SEQ_IN_INDEX,
CAST(NULL AS sys.sysname) AS COLUMN_NAME,
CAST(NULL AS sys.varchar(1)) AS COLLATION,
CAST(t1.reltuples AS int) AS CARDINALITY,
CAST(t1.relpages AS int) AS PAGES,
CAST(NULL AS sys.varchar(128)) AS FILTER_CONDITION
FROM pg_catalog.pg_class t1
    JOIN sys.schemas s1 ON s1.schema_id = t1.relnamespace
    JOIN information_schema_tsql.columns_internal t3 ON (t1.oid = t3."TABLE_OID")
    , generate_series(0,31) seq -- SQL server has max 32 columns per index
UNION
SELECT
CAST(t4."TABLE_CATALOG" AS sys.sysname) AS TABLE_QUALIFIER,
CAST(t4."TABLE_SCHEMA" AS sys.sysname) AS TABLE_OWNER,
CAST(t4."TABLE_NAME" AS sys.sysname) AS TABLE_NAME,
CASE
WHEN t5.indisunique = 't' THEN CAST(0 AS smallint)
ELSE CAST(1 AS smallint)
END AS NON_UNIQUE,
CAST(t1.relname AS sys.sysname) AS INDEX_QUALIFIER,
-- the index name created by CREATE INDEX is re-mapped, find it (by checking
-- the ones not in pg_constraint) and restoring it back before display
CAST(COALESCE((SELECT pg_catalog.string_agg(CASE WHEN option LIKE 'bbf_original_rel_name=%' THEN substring(option, 23) END, ',')
                    FROM unnest(t6.reloptions) AS option),
              CASE WHEN t8.oid > 0 THEN t6.relname
                   ELSE pg_catalog.SUBSTRING(t6.relname,1,LENGTH(t6.relname)-32-LENGTH(t1.relname)) END) AS sys.sysname) AS INDEX_NAME,
CASE
WHEN t9.c THEN CAST(1 AS smallint)
ELSE CAST(3 AS smallint)
END AS TYPE,
CAST(seq + 1 AS smallint) AS SEQ_IN_INDEX,
CAST(t4."COLUMN_NAME" AS sys.sysname) AS COLUMN_NAME,
CAST('A' AS sys.varchar(1)) AS COLLATION,
CAST(t7.n_distinct AS int) AS CARDINALITY,
CAST(0 AS int) AS PAGES, --not supported
CAST(NULL AS sys.varchar(128)) AS FILTER_CONDITION
FROM pg_catalog.pg_class t1
    JOIN sys.schemas s1 ON s1.schema_id = t1.relnamespace
    JOIN pg_catalog.pg_roles t3 ON t1.relowner = t3.oid
    JOIN information_schema_tsql.columns_internal t4 ON (t1.oid = t4."TABLE_OID")
	JOIN (pg_catalog.pg_index t5 JOIN
		pg_catalog.pg_class t6 ON t5.indexrelid = t6.oid) ON t1.oid = t5.indrelid
	JOIN pg_catalog.pg_namespace nsp ON (t1.relnamespace = nsp.oid)
	LEFT JOIN pg_catalog.pg_stats t7 ON (t1.relname = t7.tablename AND t7.schemaname = nsp.nspname)
	LEFT JOIN pg_catalog.pg_constraint t8 ON t5.indexrelid = t8.conindid
	JOIN sys.babelfish_index_map t9 ON t9.indexrelid = t5.indexrelid
    , generate_series(0,31) seq -- SQL server has max 32 columns per index
WHERE CAST(t4."ORDINAL_POSITION" AS smallint) = ANY (t5.indkey)
    AND CAST(t4."ORDINAL_POSITION" AS smallint) = t5.indkey[seq];
GRANT SELECT on sys.sp_statistics_view TO PUBLIC;

-- sp_spaceused: the numbers of sys.dm_db_partition_stats. data is the table with its LOB
-- data, index_size the rest that is used, unused what is reserved and not used.
CREATE OR REPLACE PROCEDURE sys.sp_spaceused(
	IN "@objname" sys.nvarchar(776) DEFAULT NULL,
	IN "@updateusage" sys.varchar(5) DEFAULT 'false',
	IN "@mode" sys.varchar(11) DEFAULT 'ALL',
	IN "@oneresultset" sys.bit DEFAULT 0,
	IN "@include_total_xtp_storage" sys.bit DEFAULT 0)
LANGUAGE 'pltsql'
AS $$
BEGIN
	SET NOCOUNT ON;
	DECLARE @msg sys.nvarchar(1000);
	DECLARE @id int, @type sys.varchar(2);
	DECLARE @reserved bigint, @used bigint, @data bigint, @rows bigint;

	-- There is no counter to correct: the pages are always those of the files.
	IF @updateusage IS NOT NULL AND LOWER(@updateusage) NOT IN ('true', 'false')
	BEGIN
		SET @msg = FORMATMESSAGE('''%s'' is not a valid option for the @updateusage parameter. Enter either ''true'' or ''false''.', @updateusage);
		RAISERROR(@msg, 16, 1);
		RETURN 1;
	END
	IF @mode IS NOT NULL AND UPPER(@mode) NOT IN ('ALL', 'LOCAL_ONLY', 'REMOTE_ONLY')
	BEGIN
		SET @msg = FORMATMESSAGE('''%s'' is not a valid option for the @mode parameter. Enter  ''ALL'', ''LOCAL_ONLY'' or ''REMOTE_ONLY''.', @mode);
		RAISERROR(@msg, 16, 1);
		RETURN 1;
	END

	IF @objname IS NOT NULL
	BEGIN
		IF PARSENAME(@objname, 3) IS NOT NULL AND PARSENAME(@objname, 3) <> DB_NAME()
		BEGIN
			RAISERROR('The database name component of the object qualifier must be the name of the current database.', 16, 1);
			RETURN 1;
		END
		SET @id = OBJECT_ID(@objname);
		SELECT @type = RTRIM(type) FROM sys.all_objects WHERE object_id = @id;
		IF @type IS NULL OR @type NOT IN ('U', 'S', 'V')
		BEGIN
			SET @msg = FORMATMESSAGE('The object ''%s'' does not exist in database ''%s'' or is invalid for this operation.', @objname, DB_NAME());
			RAISERROR(@msg, 16, 1);
			RETURN 1;
		END
	END
	IF UPPER(@mode) = 'REMOTE_ONLY'
	BEGIN
		RAISERROR('Cannot execute in REMOTE_ONLY mode since remote part does not exist or is invalid for this operation.', 16, 1);
		RETURN 1;
	END

	IF @objname IS NOT NULL
	BEGIN
		SELECT @reserved = SUM(reserved_page_count), @used = SUM(used_page_count),
			@data = SUM(CASE WHEN index_id < 2 THEN in_row_data_page_count + lob_used_page_count + row_overflow_used_page_count ELSE 0 END)
		FROM sys.dm_db_partition_stats WHERE object_id = @id;
		SELECT @rows = sys.babelfish_table_rows(object_id) FROM sys.all_objects WHERE object_id = @id;

		SELECT CAST(OBJECT_NAME(@id) AS sys.nvarchar(128)) AS name,
			CAST(@rows AS char(20)) AS rows,
			CAST(CAST(@reserved * 8 AS sys.varchar(15)) + ' KB' AS sys.varchar(18)) AS reserved,
			CAST(CAST(@data * 8 AS sys.varchar(15)) + ' KB' AS sys.varchar(18)) AS data,
			CAST(CAST(COALESCE(@used - @data, 0) * 8 AS sys.varchar(15)) + ' KB' AS sys.varchar(18)) AS index_size,
			CAST(CAST(COALESCE(@reserved - @used, 0) * 8 AS sys.varchar(15)) + ' KB' AS sys.varchar(18)) AS unused;
		RETURN 0;
	END

	-- The databases share the files of one PostgreSQL database, and there is no log of their own.
	-- So the size of a database is what its tables and indexes have, and nothing is unallocated.
	SELECT @reserved = COALESCE(SUM(sys.babelfish_partition_pages(partition_id, index_id, 3) + sys.babelfish_partition_pages(partition_id, index_id, 5)), 0),
		@used = COALESCE(SUM(sys.babelfish_partition_pages(partition_id, index_id, 2) + sys.babelfish_partition_pages(partition_id, index_id, 4)), 0),
		@data = COALESCE(SUM(CASE WHEN index_id < 2 THEN sys.babelfish_partition_pages(partition_id, index_id, 1) + sys.babelfish_partition_pages(partition_id, index_id, 4) ELSE 0 END), 0)
	FROM sys.partitions;

	IF @oneresultset = 1
		SELECT CAST(DB_NAME() AS sys.nvarchar(128)) AS database_name,
			CAST(CAST(CAST(@reserved / 128.0 AS decimal(15, 2)) AS sys.varchar(15)) + ' MB' AS sys.varchar(18)) AS database_size,
			CAST('0.00 MB' AS sys.varchar(18)) AS "unallocated space",
			CAST(CAST(@reserved * 8 AS sys.varchar(15)) + ' KB' AS sys.varchar(18)) AS reserved,
			CAST(CAST(@data * 8 AS sys.varchar(15)) + ' KB' AS sys.varchar(18)) AS data,
			CAST(CAST((@used - @data) * 8 AS sys.varchar(15)) + ' KB' AS sys.varchar(18)) AS index_size,
			CAST(CAST((@reserved - @used) * 8 AS sys.varchar(15)) + ' KB' AS sys.varchar(18)) AS unused;
	ELSE
	BEGIN
		SELECT CAST(DB_NAME() AS sys.nvarchar(128)) AS database_name,
			CAST(CAST(CAST(@reserved / 128.0 AS decimal(15, 2)) AS sys.varchar(15)) + ' MB' AS sys.varchar(18)) AS database_size,
			CAST('0.00 MB' AS sys.varchar(18)) AS "unallocated space";
		SELECT CAST(CAST(@reserved * 8 AS sys.varchar(15)) + ' KB' AS sys.varchar(18)) AS reserved,
			CAST(CAST(@data * 8 AS sys.varchar(15)) + ' KB' AS sys.varchar(18)) AS data,
			CAST(CAST((@used - @data) * 8 AS sys.varchar(15)) + ' KB' AS sys.varchar(18)) AS index_size,
			CAST(CAST((@reserved - @used) * 8 AS sys.varchar(15)) + ' KB' AS sys.varchar(18)) AS unused;
	END
	RETURN 0;
END;
$$;
GRANT EXECUTE ON PROCEDURE sys.sp_spaceused(sys.nvarchar, sys.varchar, sys.varchar, sys.bit, sys.bit) TO PUBLIC;

-- replaced by sys.babelfish_index_map
DROP FUNCTION sys.babelfish_index_is_clustered(pg_catalog.oid);

-- its cursor is LOCAL, and OPEN does not find a cursor after DEALLOCATE any more
CREATE OR REPLACE PROCEDURE sys.sp_babelfish_autoformat(
	IN "@tab"        sys.VARCHAR(257) DEFAULT NULL,
	IN "@orderby"    sys.VARCHAR(1000) DEFAULT '',
	IN "@printrc"    sys.bit DEFAULT 1,
	IN "@hiddencols" sys.VARCHAR(1000) DEFAULT NULL)
LANGUAGE 'pltsql'
AS $$
BEGIN
	SET NOCOUNT ON
	DECLARE @rc INT
	DECLARE @id INT
	DECLARE @objtype sys.VARCHAR(2)	
	DECLARE @msg sys.VARCHAR(200)	
	
	IF @tab IS NULL
	BEGIN
		RAISERROR('Must specify table name', 16, 1)
		RETURN		
	END
	
	IF sys.TRIM(@tab) = ''
	BEGIN
		RAISERROR('Must specify table name', 16, 1)
		RETURN		
	END	
	
	-- Since we cannot find #tmp tables in the Babelfish catalogs, we cannot check 
	-- their existence other than by trying to select from them
	-- Function sys.babelfish_get_enr_list() could be used to determine if a #tmp table
	-- exists but the columns and datatypes can still not be retrieved, it would be of 
	-- little use here. 
	-- NB: not handling uncommon but valid T-SQL syntax '<schemaname>.#tmp' for #tmp tables
	IF sys.SUBSTRING(@tab,1,1) <> '#'
	BEGIN
		SET @id = sys.OBJECT_ID(@tab)
		IF @id IS NULL
		BEGIN
			IF sys.SUBSTRING(pg_catalog.UPPER(@tab),1,4) = 'DBO.'
			BEGIN
				SET @id = sys.OBJECT_ID('SYS.' + sys.SUBSTRING(@tab,5))
			END
			IF @id IS NULL
			BEGIN		
				SET @msg = 'Table or view '''+@tab+''' not found'
				RAISERROR(@msg, 16, 1)
				RETURN		
			END
		END
	END
	
	SELECT @objtype = type COLLATE DATABASE_DEFAULT FROM sys.sysobjects WHERE id = @id 
	IF @objtype NOT IN ('U', 'S', 'V') 
	BEGIN
		SET @msg = ''''+@tab+''' is not a table or view'
		RAISERROR(@msg, 16, 1)
		RETURN		
	END
	
	-- check for 'ORDER BY', if specified
	SET @orderby = sys.TRIM(@orderby)
	IF @orderby <> ''
	BEGIN
		IF pg_catalog.UPPER(@orderby) NOT LIKE 'ORDER BY%'
		BEGIN
			RAISERROR('@orderby parameter must start with ''ORDER BY''', 16, 1)
			RETURN
		END
	END
	
	-- columns to hide in final client output
	-- assuming delimited column names do not contain spaces or commas inside the name
	-- remove any spaces around the commas:
	WHILE (sys.CHARINDEX(' ,', @hiddencols) > 0) or (sys.CHARINDEX(', ', @hiddencols) > 0)
	BEGIN
		SET @hiddencols = sys.REPLACE(@hiddencols, ' ,', ',')
		SET @hiddencols = sys.REPLACE(@hiddencols, ', ', ',')
	END
	IF sys.LEN(@hiddencols) IS NOT NULL SET @hiddencols = ',' + @hiddencols + ','
	SET @hiddencols = pg_catalog.UPPER(@hiddencols)	

	-- Need to use a guaranteed-uniquely named table as intermediate step since we cannot 
	-- access the metadata in case a #tmp table is passed as argument
	-- But when we copy the #tmp table into another table, we get all the attributes and metadata
	DECLARE @tmptab sys.VARCHAR(63) = 'sp_babelfish_autoformat' + sys.REPLACE(CAST(NEWID() AS sys.NVARCHAR(36)), '-', '')
	DECLARE @tmptab2 sys.VARCHAR(63) = 'sp_babelfish_autoformat' + sys.REPLACE(CAST(NEWID() AS sys.NVARCHAR(36)), '-', '')
	DECLARE @cmd sys.VARCHAR(1000) = 'SELECT * INTO ' + @tmptab + ' FROM ' + @tab
	
	BEGIN TRY
		-- create the first work table
		EXECUTE(@cmd)

		-- Get the columns
		SELECT 
		   c.name AS colname, c.colid AS colid, t.name AS basetype, 0 AS maxlen
		INTO #sp_bbf_autoformat
		FROM sys.syscolumns c left join sys.systypes t 
		ON c.xusertype = t.xusertype		
		WHERE c.id = sys.OBJECT_ID(@tmptab)
		ORDER BY c.colid

		-- Get max length for each column based on the data
		DECLARE @colname sys.VARCHAR(63), @basetype sys.VARCHAR(63), @maxlen int
		DECLARE c CURSOR LOCAL FOR SELECT colname, basetype, maxlen FROM #sp_bbf_autoformat ORDER BY colid
		OPEN c
		WHILE 1=1
		BEGIN
			FETCH c INTO @colname, @basetype, @maxlen
			IF @@fetch_status <> 0 BREAK
			SET @cmd = 'DECLARE @i INT SELECT @i=ISNULL(MAX(sys.LEN(CAST([' + @colname + '] AS sys.VARCHAR(500)))),4) FROM ' + @tmptab + ' UPDATE #sp_bbf_autoformat SET maxlen = @i WHERE colname = ''' + @colname + ''''
			EXECUTE(@cmd)
		END
		CLOSE c

		-- Generate the final SELECT
		DECLARE @selectlist sys.VARCHAR(8000) = ''
		DECLARE @collist sys.VARCHAR(8000) = ''
		DECLARE @fmtstart sys.VARCHAR(30) = ''
		DECLARE @fmtend sys.VARCHAR(30) = ''
		OPEN c
		WHILE 1=1
		BEGIN
			FETCH c INTO @colname, @basetype, @maxlen
			IF @@fetch_status <> 0 BREAK
			IF sys.LEN(@colname) > @maxlen SET @maxlen = sys.LEN(@colname)
			IF @maxlen <= 0 SET @maxlen = 1
			
			IF (sys.CHARINDEX(',' + pg_catalog.UPPER(@colname) + ',', @hiddencols) > 0) OR (sys.CHARINDEX(',[' + pg_catalog.UPPER(@colname) + '],', @hiddencols) > 0) 
			BEGIN
				SET @selectlist += ' [' + @colname + '],'			
			END
			ELSE 
			BEGIN
				SET @fmtstart = ''
				SET @fmtend = ''
				IF @basetype IN ('tinyint', 'smallint', 'int', 'bigint', 'decimal', 'numeric', 'real', 'float') 
				BEGIN
					SET @fmtstart = 'CAST(right(space('+CAST(@maxlen AS sys.VARCHAR)+')+'
					SET @fmtend = ','+CAST(@maxlen AS sys.VARCHAR)+') AS sys.VARCHAR(' + CAST(@maxlen AS sys.VARCHAR) + '))'
				END

				SET @selectlist += ' '+@fmtstart+'CAST([' + @colname + '] AS sys.VARCHAR(' + CAST(@maxlen AS sys.VARCHAR) + '))'+@fmtend+' AS [' + @colname + '],'
				SET @collist += '['+@colname + '],'
			END
		END
		CLOSE c
		DEALLOCATE c

		-- Remove redundant commas
		SET @collist = sys.SUBSTRING(@collist, 1, sys.LEN(@collist)-1)
		SET @selectlist = sys.SUBSTRING(@selectlist, 1, sys.LEN(@selectlist)-1)	
		SET @selectlist = 'SELECT ' + @selectlist + ' INTO ' + @tmptab2 + ' FROM ' + @tmptab + ' ' + @orderby
		
		-- create the second work table
		EXECUTE(@selectlist)
		
		-- perform the final SELECT to generate the result set for the client
		EXECUTE('SELECT ' + @collist + ' FROM ' + @tmptab2)
			
		-- PRINT rowcount if desired
		SET @rc = @@rowcount
		IF @printrc = 1
		BEGIN
			PRINT '   '
			SET @cmd = '(' + CAST(@rc AS sys.VARCHAR) + ' rows affected)'
			PRINT @cmd
		END
		
		-- Cleanup: these work tables are permanent tables after all
		EXECUTE('DROP TABLE IF EXISTS ' + @tmptab)
		EXECUTE('DROP TABLE IF EXISTS ' + @tmptab2)	
	END TRY	
	BEGIN CATCH
		-- Cleanup in case of an unexpected error
		EXECUTE('DROP TABLE IF EXISTS ' + @tmptab)
		EXECUTE('DROP TABLE IF EXISTS ' + @tmptab2)		
	END CATCH

	RETURN
END
$$;

/*
 * The name that SQL Server has for a wait, from the two columns of
 * pg_stat_activity (wait_event_type, wait_event).  All views with a wait type
 * use this function, so that they agree.  NULL if the process does not wait.
 *
 * PostgreSQL does not tell the mode of a lock in the event.  LCK_M_* is the
 * mode of the usual case here; a view that reads pg_locks knows better.
 */
CREATE OR REPLACE FUNCTION sys.babelfish_wait_type(IN wait_event_type text, IN wait_event text)
RETURNS sys.nvarchar(60)
AS $$
SELECT CAST(CASE wait_event_type
  WHEN 'Lock' THEN
    CASE wait_event
      WHEN 'relation' THEN 'LCK_M_SCH_S'
      WHEN 'virtualxid' THEN 'LCK_M_SCH_M'
      WHEN 'transactionid' THEN 'LCK_M_U'
      WHEN 'tuple' THEN 'LCK_M_U'
      WHEN 'extend' THEN 'PAGELATCH_EX'
      WHEN 'page' THEN 'PAGELATCH_EX'
      WHEN 'frozenid' THEN 'LATCH_EX'
      ELSE 'LCK_M_X'
    END
  WHEN 'LWLock' THEN
    CASE
      WHEN wait_event IN ('BufferContent', 'BtreeVacuum') THEN 'PAGELATCH_EX'
      WHEN wait_event IN ('WALInsert', 'WALBufMapping') THEN 'LOGBUFFER'
      WHEN wait_event = 'WALWrite' THEN 'WRITELOG'
      WHEN wait_event IN ('ParallelAppend', 'ParallelBtreeScan', 'ParallelHashJoin', 'ParallelQueryDSA',
                          'ParallelVacuumDSA', 'PerSessionDSA', 'PerSessionRecordType', 'PerSessionRecordTypmod',
                          'SharedTidBitmap', 'SharedTupleStore') THEN 'CXPACKET'
      WHEN wait_event = 'SyncRep' THEN 'HADR_SYNC_COMMIT'
      ELSE 'LATCH_EX'
    END
  WHEN 'BufferPin' THEN 'PAGELATCH_EX'
  WHEN 'IO' THEN
    CASE
      WHEN wait_event IN ('DataFileRead', 'DataFilePrefetch', 'AioIoCompletion', 'AioIoUringExecution',
                          'AioIoUringSubmit') THEN 'PAGEIOLATCH_SH'
      WHEN wait_event = 'DataFileExtend' THEN 'PAGEIOLATCH_EX'
      WHEN wait_event IN ('WalWrite', 'WalSync', 'WalInitWrite', 'WalInitSync', 'WalSyncMethodAssign') THEN 'WRITELOG'
      WHEN wait_event IN ('DataFileWrite', 'DataFileFlush', 'DataFileSync', 'DataFileImmediateSync',
                          'ControlFileWrite', 'ControlFileWriteUpdate', 'ControlFileSync', 'ControlFileSyncUpdate') THEN 'WRITE_COMPLETION'
      WHEN wait_event LIKE 'Basebackup%' THEN 'BACKUPIO'
      ELSE 'IO_COMPLETION'
    END
  WHEN 'IPC' THEN
    CASE
      WHEN wait_event = 'ExecuteGather' THEN 'CXCONSUMER'
      WHEN wait_event = 'BufferIo' THEN 'PAGEIOLATCH_SH'
      WHEN wait_event LIKE 'Hash%' OR wait_event LIKE 'MessageQueue%' OR wait_event LIKE 'Parallel%'
        OR wait_event IN ('AppendReady', 'BtreePage', 'BgworkerStartup', 'BgworkerShutdown') THEN 'CXPACKET'
      WHEN wait_event = 'SyncRep' THEN 'HADR_SYNC_COMMIT'
      WHEN wait_event LIKE 'Checkpoint%' THEN 'CHECKPOINT_QUEUE'
      WHEN wait_event IN ('ProcarrayGroupUpdate', 'XactGroupUpdate', 'MultixactCreation') THEN 'LATCH_EX'
      ELSE 'MISCELLANEOUS'
    END
  WHEN 'Client' THEN
    CASE WHEN wait_event IN ('ClientRead', 'ClientWrite', 'GssOpenServer', 'SslOpenServer') THEN 'ASYNC_NETWORK_IO'
         ELSE 'HADR_WORK_QUEUE' END
  WHEN 'Timeout' THEN
    CASE wait_event
      WHEN 'PgSleep' THEN 'WAITFOR'
      WHEN 'SpinDelay' THEN 'SOS_SCHEDULER_YIELD'
      WHEN 'CheckpointWriteDelay' THEN 'SLEEP_BPOOL_FLUSH'
      ELSE 'SLEEP_TASK'
    END
  WHEN 'Activity' THEN
    /* background processes that have nothing to do: tools leave these names out */
    CASE
      WHEN wait_event LIKE 'Checkpointer%' THEN 'CHECKPOINT_QUEUE'
      WHEN wait_event LIKE 'Bgwriter%' THEN 'LAZYWRITER_SLEEP'
      WHEN wait_event = 'WalWriterMain' THEN 'LOGMGR_QUEUE'
      WHEN wait_event IN ('LogicalApplyMain', 'LogicalLauncherMain', 'LogicalParallelApplyMain', 'RecoveryWalStream',
                          'ReplicationSlotsyncMain', 'ReplicationSlotsyncShutdown', 'WalReceiverMain',
                          'WalSenderMain') THEN 'HADR_WORK_QUEUE'
      ELSE 'SLEEP_TASK'
    END
  WHEN 'Extension' THEN
    CASE WHEN wait_event LIKE 'PostgresFdw%' OR wait_event LIKE 'Dblink%' THEN 'OLEDB' ELSE 'MISCELLANEOUS' END
  ELSE CASE WHEN wait_event_type IS NULL THEN NULL ELSE 'MISCELLANEOUS' END
END AS sys.nvarchar(60));
$$ LANGUAGE SQL IMMUTABLE PARALLEL SAFE;
GRANT EXECUTE ON FUNCTION sys.babelfish_wait_type(text, text) TO PUBLIC;

-- begin: running work, see src/exec_status.c
-- What the T-SQL sessions run, for the views on running work (src/exec_status.c).
-- A caller who is not a sysadmin gets the row of the own session only.
CREATE OR REPLACE FUNCTION sys.babelfish_exec_status(
  OUT pid int,
  OUT running bool,
  OUT event int,
  OUT command text,
  OUT nest_level int,
  OUT request_start timestamptz,
  OUT request_end timestamptz,
  OUT elapsed_ms bigint,
  OUT wait_ms bigint,
  OUT sql_handle bytea,
  OUT statement_start int,
  OUT statement_end int,
  OUT input_handle bytea,
  OUT session_cpu_ms bigint,
  OUT session_reads bigint,
  OUT session_writes bigint,
  OUT session_logical_reads bigint,
  OUT cpu_ms bigint,
  OUT reads bigint,
  OUT writes bigint,
  OUT logical_reads bigint,
  OUT wait_event_type text,
  OUT wait_event text,
  OUT blocker int,
  OUT xact_start timestamptz,
  OUT dbid int,
  OUT session_start timestamptz,
  OUT login text,
  OUT num_reads bigint,
  OUT num_writes bigint,
  OUT last_read timestamptz,
  OUT last_write timestamptz,
  OUT client_addr text,
  OUT client_port int,
  OUT slot int,
  OUT statement_start_time timestamptz,
  OUT objid oid,
  OUT own bool,
  OUT session_elapsed_ms bigint,
  OUT local_addr text,
  OUT local_port int,
  OUT transaction_id bigint,
  OUT connection_id sys.uniqueidentifier,
  OUT lock_type text,
  OUT lock_dbid int,
  OUT lock_entity bigint,
  OUT lock_description text,
  OUT lock_mode text,
  OUT written bool,
  OUT snapshot_xmin bigint,
  OUT tran_name text,
  OUT tran_internal bool)
RETURNS SETOF RECORD
AS 'babelfishpg_tsql', 'bbf_exec_status'
LANGUAGE C VOLATILE STRICT PARALLEL RESTRICTED ROWS 20;
GRANT EXECUTE ON FUNCTION sys.babelfish_exec_status() TO PUBLIC;

-- No row for a text that is not there any more, or that the caller may not see.
CREATE OR REPLACE FUNCTION sys.babelfish_sql_text(
  IN handle bytea,
  OUT dbid int,
  OUT objectid int,
  OUT text text)
RETURNS SETOF RECORD
AS 'babelfishpg_tsql', 'bbf_sql_text'
LANGUAGE C VOLATILE PARALLEL RESTRICTED ROWS 1;
GRANT EXECUTE ON FUNCTION sys.babelfish_sql_text(bytea) TO PUBLIC;

-- The handle of a plan names the same batch or module as the one of the text. In
-- SQL Server they begin with 5 for a module and with 6 for a batch, and a batch
-- has a plan for each database: that is in the bytes that a module has it in.
CREATE OR REPLACE FUNCTION sys.babelfish_plan_handle(sql_handle bytea, dbid int) RETURNS bytea
LANGUAGE SQL IMMUTABLE STRICT PARALLEL SAFE
RETURN CASE WHEN pg_catalog.get_byte(sql_handle, 0) = 3 THEN pg_catalog.set_byte(sql_handle, 0, 5)
  ELSE pg_catalog.set_byte(pg_catalog.set_byte(pg_catalog.set_byte(sql_handle, 0, 6), 2, dbid % 256), 3, dbid / 256) END;
GRANT EXECUTE ON FUNCTION sys.babelfish_plan_handle(bytea, int) TO PUBLIC;

CREATE OR REPLACE FUNCTION sys.dm_exec_sql_text(
  IN "@handle" sys.varbinary,
  OUT dbid smallint,
  OUT objectid int,
  OUT number smallint,
  OUT encrypted sys.bit,
  OUT text sys.nvarchar)
RETURNS SETOF RECORD
LANGUAGE SQL VOLATILE PARALLEL RESTRICTED ROWS 1
BEGIN ATOMIC
SELECT CAST(t.dbid AS smallint), t.objectid, CAST(CASE WHEN t.objectid IS NOT NULL THEN 1 END AS smallint),
  CAST(0 AS sys.bit), CAST(t.text AS sys.nvarchar)
FROM sys.babelfish_sql_text(CAST($1 AS bytea)) t;
END;
GRANT EXECUTE ON FUNCTION sys.dm_exec_sql_text(sys.varbinary) TO PUBLIC;

CREATE OR REPLACE FUNCTION sys.dm_exec_input_buffer(
  IN "@session_id" int,
  IN "@request_id" int,
  OUT event_type sys.nvarchar,
  OUT parameters smallint,
  OUT event_info sys.nvarchar)
RETURNS SETOF RECORD
LANGUAGE SQL VOLATILE PARALLEL RESTRICTED ROWS 1
BEGIN ATOMIC
SELECT CAST(CASE e.event WHEN 2 THEN 'RPC Event' ELSE 'Language Event' END AS sys.nvarchar), CAST(0 AS smallint),
  CAST(t.text AS sys.nvarchar)
FROM sys.babelfish_exec_status() e
LEFT JOIN LATERAL sys.babelfish_sql_text(e.input_handle) t ON true
WHERE e.pid = $1 AND COALESCE($2, 0) = 0;
END;
GRANT EXECUTE ON FUNCTION sys.dm_exec_input_buffer(int, int) TO PUBLIC;

-- The principal_id of the user that a login is in a database.
CREATE OR REPLACE FUNCTION sys.babelfish_login_user_id(login name, dbid int) RETURNS int
LANGUAGE SQL STABLE PARALLEL SAFE
BEGIN ATOMIC
SELECT CAST(r.oid AS int) FROM sys.babelfish_sysdatabases d
JOIN sys.babelfish_authid_user_ext u ON u.database_name = d.name COLLATE sys.database_default
JOIN pg_catalog.pg_roles r ON r.rolname = u.rolname
WHERE d.dbid = $2 AND (u.login_name = $1 OR u.orig_username = 'dbo')
ORDER BY (u.login_name = $1) DESC, r.oid LIMIT 1;
END;
GRANT EXECUTE ON FUNCTION sys.babelfish_login_user_id(name, int) TO PUBLIC;

CREATE OR REPLACE FUNCTION sys.babelfish_task_address(pid int) RETURNS bytea
LANGUAGE SQL IMMUTABLE STRICT PARALLEL SAFE
RETURN pg_catalog.int8send(CAST($1 AS bigint));
GRANT EXECUTE ON FUNCTION sys.babelfish_task_address(int) TO PUBLIC;

-- The locks in the terms of SQL Server (src/exec_locks.c). The database is NULL
-- when it is the current one of the session.
CREATE OR REPLACE FUNCTION sys.babelfish_exec_locks(
  OUT pid int,
  OUT type text,
  OUT dbid int,
  OUT description text,
  OUT entity bigint,
  OUT mode text,
  OUT granted bool,
  OUT owner text,
  OUT wait_ms bigint)
RETURNS SETOF RECORD
AS 'babelfishpg_tsql', 'bbf_exec_locks'
LANGUAGE C VOLATILE STRICT PARALLEL RESTRICTED ROWS 100;
GRANT EXECUTE ON FUNCTION sys.babelfish_exec_locks() TO PUBLIC;

-- The wait type: of a lock by its mode, of anything else by sys.babelfish_wait_type
CREATE OR REPLACE FUNCTION sys.babelfish_request_wait_type(lock_mode text, event_type text, event text) RETURNS sys.nvarchar(60)
LANGUAGE SQL IMMUTABLE PARALLEL SAFE
RETURN CASE WHEN $1 IS NULL THEN sys.babelfish_wait_type($2, $3)
  ELSE CAST('LCK_M_' || CASE $1
    WHEN 'RangeS-S' THEN 'RS_S'
    WHEN 'RangeS-U' THEN 'RS_U'
    WHEN 'RangeI-N' THEN 'RIn_NL'
    WHEN 'RangeX-X' THEN 'RX_X'
    ELSE pg_catalog.upper(pg_catalog.replace($1, '-', '_')) END AS sys.nvarchar(60)) END;
GRANT EXECUTE ON FUNCTION sys.babelfish_request_wait_type(text, text, text) TO PUBLIC;

-- The resource as in sys.dm_exec_requests, or as in sys.sysprocesses
CREATE OR REPLACE FUNCTION sys.babelfish_wait_resource(type text, dbid int, entity bigint, description text, old_names bool) RETURNS text
LANGUAGE SQL IMMUTABLE PARALLEL SAFE
RETURN CASE
  WHEN $1 IS NULL THEN ''
  WHEN $1 = 'OBJECT' THEN CASE WHEN $5 THEN 'TAB: ' || $2 || ':' || $3 || ':0' ELSE 'OBJECT: ' || $2 || ':' || $3 || ':0 ' END
  WHEN $1 = 'KEY' THEN 'KEY: ' || $2 || ':' || $3 || ' ' || $4
  WHEN $1 = 'APPLICATION' THEN CASE WHEN $5 THEN 'APP: ' ELSE 'APPLICATION: ' END || $2 || ':' || $4
  ELSE $1 || ': ' || $2 || ':' || $4
END;
GRANT EXECUTE ON FUNCTION sys.babelfish_wait_resource(text, int, bigint, text, bool) TO PUBLIC;

-- DBCC OPENTRAN: checks the database and the rights
CREATE OR REPLACE FUNCTION sys.babelfish_dbcc_opentran_db(db text) RETURNS int
AS 'babelfishpg_tsql', 'bbf_dbcc_opentran_db'
LANGUAGE C STABLE STRICT PARALLEL SAFE;
GRANT EXECUTE ON FUNCTION sys.babelfish_dbcc_opentran_db(text) TO PUBLIC;

-- What statements, batches and procedures cost (src/exec_stats.c). Times are in
-- microseconds. No row for a caller who is not a sysadmin.
CREATE OR REPLACE FUNCTION sys.babelfish_query_stats(
  IN whole bool,
  OUT sql_handle bytea,
  OUT dbid int,
  OUT objid int,
  OUT is_trigger bool,
  OUT statement_start int,
  OUT statement_end int,
  OUT created timestamptz,
  OUT last_start timestamptz,
  OUT calls bigint,
  OUT query_hash bytea,
  OUT text_size int,
  OUT has_parameters bool,
  OUT total_cpu bigint,
  OUT last_cpu bigint,
  OUT min_cpu bigint,
  OUT max_cpu bigint,
  OUT total_elapsed bigint,
  OUT last_elapsed bigint,
  OUT min_elapsed bigint,
  OUT max_elapsed bigint,
  OUT total_logical_reads bigint,
  OUT last_logical_reads bigint,
  OUT min_logical_reads bigint,
  OUT max_logical_reads bigint,
  OUT total_reads bigint,
  OUT last_reads bigint,
  OUT min_reads bigint,
  OUT max_reads bigint,
  OUT total_writes bigint,
  OUT last_writes bigint,
  OUT min_writes bigint,
  OUT max_writes bigint,
  OUT total_rows bigint,
  OUT last_rows bigint,
  OUT min_rows bigint,
  OUT max_rows bigint,
  OUT total_spills bigint,
  OUT last_spills bigint,
  OUT min_spills bigint,
  OUT max_spills bigint)
RETURNS SETOF RECORD
AS 'babelfishpg_tsql', 'bbf_query_stats'
LANGUAGE C VOLATILE STRICT PARALLEL RESTRICTED ROWS 1000;
GRANT EXECUTE ON FUNCTION sys.babelfish_query_stats(bool) TO PUBLIC;

-- Equal for statements that differ only in their constants. NULL for a text that
-- the caller may not see.
CREATE OR REPLACE FUNCTION sys.babelfish_query_hash(handle bytea, statement_start int, statement_end int) RETURNS bytea
AS 'babelfishpg_tsql', 'bbf_query_hash'
LANGUAGE C VOLATILE STRICT PARALLEL RESTRICTED;
GRANT EXECUTE ON FUNCTION sys.babelfish_query_hash(bytea, int, int) TO PUBLIC;

-- The object of a handle, or error 569 with the name of the function
CREATE OR REPLACE FUNCTION sys.babelfish_handle_object(IN handle bytea, IN fname text, OUT dbid int, OUT objectid int, OUT sql_handle bytea)
AS 'babelfishpg_tsql', 'bbf_handle_object'
LANGUAGE C STABLE STRICT PARALLEL SAFE;
GRANT EXECUTE ON FUNCTION sys.babelfish_handle_object(bytea, text) TO PUBLIC;

-- A plan is NULL: the plans of PostgreSQL cannot be written as a showplan.
CREATE OR REPLACE FUNCTION sys.dm_exec_query_plan(
  IN plan_handle sys.varbinary(64),
  OUT dbid smallint,
  OUT objectid int,
  OUT number smallint,
  OUT encrypted sys.bit,
  OUT query_plan xml)
RETURNS SETOF RECORD
LANGUAGE SQL STABLE PARALLEL SAFE ROWS 1
BEGIN ATOMIC
SELECT CAST(o.dbid AS smallint), o.objectid, CASE WHEN o.objectid IS NOT NULL THEN CAST(1 AS smallint) END, CAST(0 AS sys.bit), CAST(NULL AS xml)
FROM sys.babelfish_handle_object(CAST(plan_handle AS bytea), 'dm_exec_query_plan') o WHERE plan_handle IS NOT NULL;
END;
GRANT EXECUTE ON FUNCTION sys.dm_exec_query_plan(sys.varbinary) TO PUBLIC;

CREATE OR REPLACE FUNCTION sys.dm_exec_text_query_plan(
  IN plan_handle sys.varbinary(64),
  IN statement_start_offset int,
  IN statement_end_offset int,
  OUT dbid smallint,
  OUT objectid int,
  OUT number smallint,
  OUT encrypted sys.bit,
  OUT query_plan sys.nvarchar)
RETURNS SETOF RECORD
LANGUAGE SQL STABLE PARALLEL SAFE ROWS 1
BEGIN ATOMIC
SELECT CAST(o.dbid AS smallint), o.objectid, CASE WHEN o.objectid IS NOT NULL THEN CAST(1 AS smallint) END, CAST(0 AS sys.bit), CAST(NULL AS sys.nvarchar)
FROM sys.babelfish_handle_object(CAST(plan_handle AS bytea), 'dm_exec_text_query_plan') o WHERE plan_handle IS NOT NULL;
END;
GRANT EXECUTE ON FUNCTION sys.dm_exec_text_query_plan(sys.varbinary, int, int) TO PUBLIC;

-- The SET options and the language are those of the caller: one plan serves all here.
CREATE OR REPLACE FUNCTION sys.dm_exec_plan_attributes(
  IN plan_handle sys.varbinary(64),
  OUT attribute sys.nvarchar(128),
  OUT value sys.sql_variant,
  OUT is_cache_key sys.bit)
RETURNS SETOF RECORD
LANGUAGE SQL STABLE PARALLEL RESTRICTED ROWS 29
BEGIN ATOMIC
SELECT CAST(a.name AS sys.nvarchar(128)), a.value, CAST(a.is_key AS sys.bit)
FROM sys.babelfish_handle_object(CAST(plan_handle AS bytea), 'dm_exec_plan_attributes') o
CROSS JOIN LATERAL (VALUES
  (1, 'set_options', CAST(CAST(249 AS int) AS sys.sql_variant), 1),
  (2, 'objectid', CAST(CAST(COALESCE(o.objectid, 0) AS int) AS sys.sql_variant), 1),
  (3, 'dbid', CAST(CAST(COALESCE(o.dbid, 0) AS int) AS sys.sql_variant), 1),
  (4, 'dbid_execute', CAST(CAST(COALESCE(o.dbid, 0) AS int) AS sys.sql_variant), 1),
  (5, 'user_id', CAST(CAST(1 AS int) AS sys.sql_variant), 1),
  (6, 'language_id', CAST(CAST(0 AS smallint) AS sys.sql_variant), 1),
  (7, 'date_format', CAST(CAST(1 AS smallint) AS sys.sql_variant), 1),
  (8, 'date_first', CAST(CAST(7 AS sys.tinyint) AS sys.sql_variant), 1),
  (9, 'compat_level', CAST(CAST(160 AS sys.tinyint) AS sys.sql_variant), 1),
  (10, 'status', CAST(CAST(0 AS int) AS sys.sql_variant), 1),
  (11, 'required_cursor_options', CAST(CAST(0 AS int) AS sys.sql_variant), 1),
  (12, 'acceptable_cursor_options', CAST(CAST(0 AS int) AS sys.sql_variant), 1),
  (13, 'merge_action_type', CAST(CAST(0 AS smallint) AS sys.sql_variant), 1),
  (14, 'is_replication_specific', CAST(CAST(0 AS int) AS sys.sql_variant), 1),
  (15, 'optional_spid', CAST(CAST(0 AS int) AS sys.sql_variant), 1),
  (16, 'optional_clr_trigger_dbid', CAST(CAST(0 AS int) AS sys.sql_variant), 1),
  (17, 'optional_clr_trigger_objid', CAST(CAST(0 AS int) AS sys.sql_variant), 1),
  (18, 'parent_plan_handle', CAST(NULL AS sys.sql_variant), 1),
  (19, 'inuse_exec_context', CAST(CAST(0 AS int) AS sys.sql_variant), 0),
  (20, 'free_exec_context', CAST(CAST(0 AS int) AS sys.sql_variant), 0),
  (21, 'hits_exec_context', CAST(CAST(0 AS int) AS sys.sql_variant), 0),
  (22, 'misses_exec_context', CAST(CAST(0 AS int) AS sys.sql_variant), 0),
  (23, 'removed_exec_context', CAST(CAST(0 AS int) AS sys.sql_variant), 0),
  (24, 'inuse_cursors', CAST(CAST(0 AS int) AS sys.sql_variant), 0),
  (25, 'free_cursors', CAST(CAST(0 AS int) AS sys.sql_variant), 0),
  (26, 'hits_cursors', CAST(CAST(0 AS int) AS sys.sql_variant), 0),
  (27, 'misses_cursors', CAST(CAST(0 AS int) AS sys.sql_variant), 0),
  (28, 'removed_cursors', CAST(CAST(0 AS int) AS sys.sql_variant), 0),
  (29, 'sql_handle', CAST(CAST(o.sql_handle AS sys.varbinary(64)) AS sys.sql_variant), 0)) a(n, name, value, is_key)
WHERE plan_handle IS NOT NULL ORDER BY a.n;
END;
GRANT EXECUTE ON FUNCTION sys.dm_exec_plan_attributes(sys.varbinary) TO PUBLIC;

DO $$
DECLARE
    exception_message text;
BEGIN
    -- names and types of columns change
    ALTER VIEW sys.sysprocesses RENAME TO sysprocesses_deprecated_in_6_1_0;
EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS
    exception_message = MESSAGE_TEXT;
    RAISE WARNING '%', exception_message;
END;
$$;

DO $$
DECLARE
    exception_message text;
BEGIN
    -- names and types of columns change
    ALTER VIEW sys.dm_exec_connections RENAME TO dm_exec_connections_deprecated_in_6_1_0;
EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS
    exception_message = MESSAGE_TEXT;
    RAISE WARNING '%', exception_message;
END;
$$;

create or replace view sys.sysprocesses as
select
  a.pid as spid
  , 0::smallint as kpid
  , coalesce(e.blocker, case when a.wait_event_type = 'Lock' then (pg_catalog.pg_blocking_pids(a.pid))[1] end, 0) as blocked
  , cast(case
      when w.wait_type is null then '\x0000'::bytea
      when w.wait_type = 'LCK_M_SCH_S' then '\x0001'::bytea
      when w.wait_type = 'LCK_M_SCH_M' then '\x0002'::bytea
      when w.wait_type = 'LCK_M_S' then '\x0003'::bytea
      when w.wait_type = 'LCK_M_U' then '\x0004'::bytea
      when w.wait_type = 'LCK_M_X' then '\x0005'::bytea
      when w.wait_type = 'LCK_M_IS' then '\x0006'::bytea
      when w.wait_type = 'LCK_M_IU' then '\x0007'::bytea
      when w.wait_type = 'LCK_M_IX' then '\x0008'::bytea
      when w.wait_type = 'LCK_M_SIX' then '\x000b'::bytea
      when w.wait_type = 'LCK_M_RS_S' then '\x000d'::bytea
      when w.wait_type = 'LCK_M_RS_U' then '\x000e'::bytea
      when w.wait_type = 'LCK_M_RIn_NL' then '\x000f'::bytea
      when w.wait_type = 'WAITFOR' then '\x0128'::bytea
    end as sys.binary(2)) as waittype
  , case when w.wait_type is null then 0 else coalesce(e.wait_ms, 0) end::bigint as waittime
  , cast(coalesce(w.wait_type, 'MISCELLANEOUS') as sys.nchar(32)) as lastwaittype
  , cast(sys.babelfish_wait_resource(e.lock_type, coalesce(e.lock_dbid, t.database_id), e.lock_entity, e.lock_description, true) as sys.nchar(256)) as waitresource
  , coalesce(t.database_id, 0)::smallint as dbid
  , sys.babelfish_login_user_id(a.usename, t.database_id) as uid
  , least(coalesce(e.session_cpu_ms, 0), 2147483647)::int as cpu
  , coalesce(e.session_reads + e.session_writes, 0)::bigint as physical_io
  , 4::int as memusage
  , cast(a.backend_start as sys.datetime) as login_time
  , cast(coalesce(e.request_start, a.query_start, a.backend_start) as sys.datetime) as last_batch
  , 0::smallint as ecid
  , coalesce(t.trancount, 0)::smallint as open_tran
  , cast(case
      when e.own then 'runnable'
      when e.running and w.wait_type is null then 'running'
      when e.running then 'suspended'
      when t.procid is not null then 'sleeping'
      else a.state
    end as sys.nchar(30)) as status
  , cast(cast(cast(a.usesysid as int) as sys.varbinary(85)) as sys.binary(86)) as sid
  , cast(t.host_name as sys.nchar(128)) as hostname
  , cast(a.application_name as sys.nchar(128)) as program_name
  , t.client_pid::sys.nchar(10) as hostprocess
  , cast(case when e.running then e.command when t.procid is not null then 'AWAITING COMMAND'
      -- a session of the PostgreSQL port: not if it can have a password in it
      when a.query ~* 'password|passphrase|secret|pwd|(en|de)cryption|sp_add(login|linked|approle)|sp_setapprole|openrowset|opendatasource' then '' else a.query end as sys.nchar(26)) as cmd
  , cast(case when l.type = 'U' then split_part(l.orig_loginname::text, chr(92), 1) else '' end as sys.nchar(128)) as nt_domain
  , cast(case when l.type = 'U' then split_part(l.orig_loginname::text, chr(92), 2) else '' end as sys.nchar(128)) as nt_username
  , cast('' as sys.nchar(12)) as net_address
  , cast('TCP/IP' as sys.nchar(12)) as net_library
  , cast(coalesce(l.orig_loginname::text, a.usename::text) as sys.nchar(128)) as loginame
  , cast(t.context_info as sys.binary(128)) as context_info
  , cast(coalesce(pg_catalog.substring(case when e.running then e.sql_handle else e.input_handle end, 1, 20), pg_catalog.decode('', 'hex')) as sys.binary(20)) as sql_handle
  , case when e.running then e.statement_start else 0 end as stmt_start
  , case when e.running then e.statement_end else 0 end as stmt_end
  , 0::int as request_id
  , cast(null as sys.varbinary(8)) as page_resource
from pg_catalog.pg_stat_activity a
left join sys.tsql_stat_get_activity('sessions') as t on a.pid = t.procid
left join sys.babelfish_exec_status() as e on a.pid = e.pid
left join sys.babelfish_authid_login_ext as l on l.rolname = a.usename
cross join lateral (select case when e.running or t.procid is null and a.state = 'active'
  then sys.babelfish_request_wait_type(e.lock_mode, a.wait_event_type, a.wait_event) end as wait_type) w
where a.datname = current_database() /* current physical database will always be babelfish database */
-- a caller who is not a sysadmin sees the own session only
and (a.pid = pg_catalog.pg_backend_pid() or pg_catalog.pg_has_role(session_user, 'sysadmin', 'USAGE'));
GRANT SELECT ON sys.sysprocesses TO PUBLIC;

create or replace view sys.dm_exec_sessions
  as
  select d.procid as session_id
    , a.backend_start::sys.datetime as login_time
    , d.host_name::sys.nvarchar(128) as host_name
    , a.application_name::sys.nvarchar(128) as program_name
    , d.client_pid as host_process_id
    , d.client_version as client_version
    , d.library_name::sys.nvarchar(32) as client_interface_name
    , CAST(CAST(a.usesysid AS int) AS sys.varbinary(85)) as security_id
    , COALESCE(l.orig_loginname::text, a.usename::text)::sys.nvarchar(128) as login_name
    , (CASE WHEN l.type = 'U' THEN split_part(l.orig_loginname::text, chr(92), 1) END)::sys.nvarchar(128) as nt_domain
    , (CASE WHEN l.type = 'U' THEN split_part(l.orig_loginname::text, chr(92), 2) END)::sys.nvarchar(128) as nt_user_name
    , (CASE WHEN e.running THEN 'running' ELSE 'sleeping' END)::sys.nvarchar(30) as status
    , d.context_info::sys.varbinary(128) as context_info
    , LEAST(COALESCE(e.session_cpu_ms, 0), 2147483647)::integer as cpu_time
    , 4::integer as memory_usage
    , LEAST(COALESCE(e.session_cpu_ms, 0), 2147483647)::integer as total_scheduled_time
    , LEAST(COALESCE(e.session_elapsed_ms, 0), 2147483647)::integer as total_elapsed_time
    , 4::integer as endpoint_id
    , COALESCE(e.request_start, a.backend_start)::sys.datetime as last_request_start_time
    , e.request_end::sys.datetime as last_request_end_time
    , COALESCE(e.session_reads, 0)::bigint as "reads"
    , COALESCE(e.session_writes, 0)::bigint as "writes"
    , COALESCE(e.session_logical_reads, 0)::bigint as logical_reads
    , CAST(1 as sys.bit) as is_user_process
    , d.textsize as text_size
    , d.language::sys.nvarchar(128) as language
    , 'ymd'::sys.nvarchar(3) as date_format-- Bld 173 lacks support for SET DATEFORMAT and always expects ymd
    , d.datefirst::smallint as date_first -- Bld 173 lacks support for SET DATEFIRST and always returns 7
    , CAST(CAST(d.quoted_identifier as integer) as sys.bit) as quoted_identifier
    , CAST(CAST(d.arithabort as integer) as sys.bit) as arithabort
    , CAST(CAST(d.ansi_null_dflt_on as integer) as sys.bit) as ansi_null_dflt_on
    , CAST(CAST(d.ansi_defaults as integer) as sys.bit) as ansi_defaults
    , CAST(CAST(d.ansi_warnings as integer) as sys.bit) as ansi_warnings
    , CAST(CAST(d.ansi_padding as integer) as sys.bit) as ansi_padding
    , CAST(CAST(d.ansi_nulls as integer) as sys.bit) as ansi_nulls
    , CAST(CAST(d.concat_null_yields_null as integer) as sys.bit) as concat_null_yields_null
    , d.transaction_isolation::smallint as transaction_isolation_level
    , d.lock_timeout as lock_timeout
    , 0 as deadlock_priority
    , d.row_count as row_count
    , d.error as prev_error
    , CAST(CAST(a.usesysid AS int) AS sys.varbinary(85)) as original_security_id
    , COALESCE(l.orig_loginname::text, a.usename::text)::sys.nvarchar(128) as original_login_name
    , null::sys.datetime as last_successful_logon
    , null::sys.datetime as last_unsuccessful_logon
    , null::bigint as unsuccessful_logons
    , 2::int as group_id
    , d.database_id::smallint as database_id
    , 1 as authenticating_database_id
    , d.trancount as open_transaction_count
    , 0::bigint as page_server_reads
    , null::sys.uniqueidentifier as contained_availability_group_id
  from sys.tsql_stat_get_activity('sessions') AS d
  LEFT JOIN pg_catalog.pg_stat_activity AS a ON (a.pid = d.procid)
  LEFT JOIN sys.babelfish_exec_status() AS e ON (e.pid = d.procid)
  LEFT JOIN sys.babelfish_authid_login_ext AS l ON (l.rolname = a.usename);
  GRANT SELECT ON sys.dm_exec_sessions TO PUBLIC;

create or replace view sys.dm_exec_connections
 as
 select d.procid as session_id
   , d.procid as most_recent_session_id
   , a.backend_start::sys.datetime as connect_time
   , 'TCP'::sys.nvarchar(40) as net_transport
   , 'TSQL'::sys.nvarchar(40) as protocol_type
   , d.protocol_version as protocol_version
   , CAST(4 as int) as endpoint_id
   , d.encrypyt_option::sys.nvarchar(40) as encrypt_option
   , (CASE WHEN l.type = 'U' THEN 'KERBEROS' ELSE 'SQL' END)::sys.nvarchar(40) as auth_scheme
   , 0::smallint as node_affinity
   , LEAST(COALESCE(e.num_reads, 0), 2147483647)::int as num_reads
   , LEAST(COALESCE(e.num_writes, 0), 2147483647)::int as num_writes
   , e.last_read::sys.datetime as last_read
   , e.last_write::sys.datetime as last_write
   , d.packet_size as net_packet_size
   , pg_catalog.host(a.client_addr)::sys.nvarchar(48) as client_net_address
   , a.client_port as client_tcp_port
   , e.local_addr::sys.nvarchar(48) as local_net_address
   , e.local_port as local_tcp_port
   , e.connection_id as connection_id
   , null::sys.uniqueidentifier as parent_connection_id
   , e.input_handle::sys.varbinary(64) as most_recent_sql_handle
 from sys.tsql_stat_get_activity('connections') AS d
 LEFT JOIN pg_catalog.pg_stat_activity AS a ON (a.pid = d.procid)
 LEFT JOIN sys.babelfish_exec_status() AS e ON (e.pid = d.procid)
 LEFT JOIN sys.babelfish_authid_login_ext AS l ON (l.rolname = a.usename);
 GRANT SELECT ON sys.dm_exec_connections TO PUBLIC;

CALL sys.babelfish_drop_deprecated_object('view', 'sys', 'sysprocesses_deprecated_in_6_1_0');
CALL sys.babelfish_drop_deprecated_object('view', 'sys', 'dm_exec_connections_deprecated_in_6_1_0');

-- One row for each session that runs something now. A session id is the process
-- id of the server process, as in @@SPID, KILL and sys.dm_exec_sessions, and it
-- can be larger than a smallint.
CREATE OR REPLACE VIEW sys.dm_exec_requests AS
SELECT
  e.pid AS session_id,
  0 AS request_id,
  CAST(e.request_start AS sys.datetime) AS start_time,
  CAST(CASE WHEN w.wait_type IS NULL THEN 'running' ELSE 'suspended' END AS sys.nvarchar(30)) AS status,
  CAST(e.command AS sys.nvarchar(32)) AS command,
  CAST(e.sql_handle AS sys.varbinary(64)) AS sql_handle,
  e.statement_start AS statement_start_offset,
  e.statement_end AS statement_end_offset,
  CAST(sys.babelfish_plan_handle(e.sql_handle, e.dbid) AS sys.varbinary(64)) AS plan_handle,
  CAST(d.database_id AS smallint) AS database_id,
  COALESCE(sys.babelfish_login_user_id(CAST(e.login AS name), d.database_id), 1) AS user_id,
  e.connection_id AS connection_id,
  e.blocker AS blocking_session_id,
  CAST(w.wait_type AS sys.nvarchar(60)) AS wait_type,
  CAST(CASE WHEN w.wait_type IS NULL THEN 0 ELSE LEAST(e.wait_ms, 2147483647) END AS int) AS wait_time,
  CAST(COALESCE(w.wait_type, 'MISCELLANEOUS') AS sys.nvarchar(60)) AS last_wait_type,
  CAST(sys.babelfish_wait_resource(e.lock_type, COALESCE(e.lock_dbid, d.database_id), e.lock_entity, e.lock_description, false) AS sys.nvarchar(256)) AS wait_resource,
  d.trancount AS open_transaction_count,
  1 AS open_resultset_count,
  e.transaction_id AS transaction_id,
  CAST(d.context_info AS sys.varbinary(128)) AS context_info,
  CAST(0 AS real) AS percent_complete,
  CAST(0 AS bigint) AS estimated_completion_time,
  CAST(LEAST(e.cpu_ms, 2147483647) AS int) AS cpu_time,
  CAST(LEAST(e.elapsed_ms, 2147483647) AS int) AS total_elapsed_time,
  0 AS scheduler_id,
  CAST(sys.babelfish_task_address(e.pid) AS sys.varbinary(8)) AS task_address,
  e.reads AS reads,
  e.writes AS writes,
  e.logical_reads AS logical_reads,
  d.textsize AS text_size,
  CAST(d.language AS sys.nvarchar(128)) AS language,
  CAST('ymd' AS sys.nvarchar(3)) AS date_format,
  CAST(d.datefirst AS smallint) AS date_first,
  CAST(CAST(d.quoted_identifier AS int) AS sys.bit) AS quoted_identifier,
  CAST(CAST(d.arithabort AS int) AS sys.bit) AS arithabort,
  CAST(CAST(d.ansi_null_dflt_on AS int) AS sys.bit) AS ansi_null_dflt_on,
  CAST(CAST(d.ansi_defaults AS int) AS sys.bit) AS ansi_defaults,
  CAST(CAST(d.ansi_warnings AS int) AS sys.bit) AS ansi_warnings,
  CAST(CAST(d.ansi_padding AS int) AS sys.bit) AS ansi_padding,
  CAST(CAST(d.ansi_nulls AS int) AS sys.bit) AS ansi_nulls,
  CAST(CAST(d.concat_null_yields_null AS int) AS sys.bit) AS concat_null_yields_null,
  CAST(d.transaction_isolation AS smallint) AS transaction_isolation_level,
  d.lock_timeout AS lock_timeout,
  0 AS deadlock_priority,
  d.row_count AS row_count,
  d.error AS prev_error,
  e.nest_level AS nest_level,
  0 AS granted_query_memory,
  CAST(0 AS sys.bit) AS executing_managed_code,
  2 AS group_id,
  CAST(sys.babelfish_query_hash(e.sql_handle, e.statement_start, e.statement_end) AS sys.binary(8)) AS query_hash,
  CAST(NULL AS sys.binary(8)) AS query_plan_hash,
  CAST(NULL AS sys.varbinary(64)) AS statement_sql_handle,
  CAST(NULL AS bigint) AS statement_context_id,
  1 AS dop,
  CAST(NULL AS int) AS parallel_worker_count,
  CAST(NULL AS sys.uniqueidentifier) AS external_script_request_id,
  CAST(0 AS sys.bit) AS is_resumable,
  CAST(NULL AS sys.varbinary(8)) AS page_resource,
  CAST(0 AS bigint) AS page_server_reads,
  CAST(NULL AS sys.uniqueidentifier) AS dist_statement_id,
  CAST(NULL AS sys.nvarchar(255)) AS label
FROM sys.babelfish_exec_status() e
JOIN sys.tsql_stat_get_activity('sessions') d ON d.procid = e.pid
CROSS JOIN LATERAL (SELECT sys.babelfish_request_wait_type(e.lock_mode, e.wait_event_type, e.wait_event) AS wait_type) w
WHERE e.running;
GRANT SELECT ON sys.dm_exec_requests TO PUBLIC;

-- The locks. PostgreSQL has the locks of rows in the rows: one that nobody waits
-- for is not here, see src/exec_locks.c.
CREATE OR REPLACE VIEW sys.dm_tran_locks AS
SELECT
  CAST(l.type AS sys.nvarchar(60)) AS resource_type,
  CAST('' AS sys.nvarchar(60)) AS resource_subtype,
  COALESCE(l.dbid, d.database_id, 0) AS resource_database_id,
  CAST(l.description AS sys.nvarchar(256)) AS resource_description,
  l.entity AS resource_associated_entity_id,
  0 AS resource_lock_partition,
  CAST(l.mode AS sys.nvarchar(60)) AS request_mode,
  CAST('LOCK' AS sys.nvarchar(60)) AS request_type,
  CAST(CASE WHEN l.granted THEN 'GRANT' ELSE 'WAIT' END AS sys.nvarchar(60)) AS request_status,
  CAST(1 AS smallint) AS request_reference_count,
  CASE WHEN l.type IN ('APPLICATION', 'DATABASE') THEN 0 ELSE 33554432 END AS request_lifetime,
  l.pid AS request_session_id,
  0 AS request_exec_context_id,
  0 AS request_request_id,
  CAST(CASE WHEN l.type = 'APPLICATION' AND d.trancount = 0 THEN 'SESSION' ELSE l.owner END AS sys.nvarchar(60)) AS request_owner_type,
  CASE WHEN l.type = 'DATABASE' OR l.type = 'APPLICATION' AND d.trancount = 0 THEN 0 ELSE COALESCE(e.transaction_id, 0) END AS request_owner_id,
  CAST('00000000-0000-0000-0000-000000000000' AS sys.uniqueidentifier) AS request_owner_guid,
  CAST('0x' || pg_catalog.lpad(pg_catalog.upper(pg_catalog.to_hex(l.pid)), 16, '0') || CASE WHEN l.type = 'DATABASE' THEN ':0:0' ELSE ':1:1' END AS sys.nvarchar(32)) AS request_owner_lockspace_id,
  CAST(sys.babelfish_task_address(l.pid) AS sys.varbinary(8)) AS lock_owner_address
FROM sys.babelfish_exec_locks() l
LEFT JOIN sys.tsql_stat_get_activity('sessions') d ON d.procid = l.pid
LEFT JOIN sys.babelfish_exec_status() e ON e.pid = l.pid;
GRANT SELECT ON sys.dm_tran_locks TO PUBLIC;

-- One row for each session that runs something, and waits, and for each session
-- that it waits for.
CREATE OR REPLACE VIEW sys.dm_os_waiting_tasks AS
SELECT
  CAST(sys.babelfish_task_address(e.pid) AS sys.varbinary(8)) AS waiting_task_address,
  e.pid AS session_id,
  0 AS exec_context_id,
  e.wait_ms AS wait_duration_ms,
  CAST(w.wait_type AS sys.nvarchar(60)) AS wait_type,
  CAST(CASE WHEN e.lock_type IS NOT NULL THEN pg_catalog.substring(pg_catalog.decode(r.id, 'hex'), 1, 8) END AS sys.varbinary(8)) AS resource_address,
  CAST(CASE WHEN b.blocker > 0 THEN sys.babelfish_task_address(b.blocker) END AS sys.varbinary(8)) AS blocking_task_address,
  b.blocker AS blocking_session_id,
  CASE WHEN b.blocker IS NOT NULL THEN 0 END AS blocking_exec_context_id,
  CAST(CASE
    WHEN e.lock_type IS NULL THEN NULL
    WHEN e.lock_type = 'KEY' THEN 'keylock hobtid=' || e.lock_entity || ' dbid=' || r.dbid || r.lock || r.entity
    WHEN e.lock_type = 'RID' THEN 'ridlock fileid=1 pageid=' || pg_catalog.split_part(e.lock_description, ':', 2) || ' dbid=' || r.dbid || r.lock || r.entity
    WHEN e.lock_type = 'PAGE' THEN 'pagelock fileid=1 pageid=' || pg_catalog.split_part(e.lock_description, ':', 2) || ' dbid=' || r.dbid || ' subresource=FULL' || r.lock || r.entity
    WHEN e.lock_type = 'OBJECT' THEN 'objectlock lockPartition=0 objid=' || e.lock_entity || ' subresource=FULL dbid=' || r.dbid || r.lock || r.entity
    WHEN e.lock_type = 'APPLICATION' THEN 'applicationlock hash=' || pg_catalog.regexp_replace(e.lock_description, '^0:\[(.*)\]:\((.*)\)$', '\1\2') || ' databasePrincipalId=0 dbid=' || r.dbid || r.lock
    WHEN e.lock_type = 'DATABASE' THEN 'databaselock subresource=FULL dbid=' || r.dbid || r.lock
    ELSE pg_catalog.lower(e.lock_type) || 'lock ' || e.lock_description || ' dbid=' || r.dbid || r.lock
  END AS sys.nvarchar(3072)) AS resource_description
FROM sys.babelfish_exec_status() e
LEFT JOIN sys.tsql_stat_get_activity('sessions') d ON d.procid = e.pid
CROSS JOIN LATERAL (SELECT sys.babelfish_request_wait_type(e.lock_mode, e.wait_event_type, e.wait_event) AS wait_type) w
LEFT JOIN LATERAL (
  SELECT DISTINCT CASE p WHEN 0 THEN -2 ELSE p END AS blocker FROM pg_catalog.unnest(pg_catalog.pg_blocking_pids(e.pid)) p
  WHERE e.wait_event_type = 'Lock') b ON true
CROSS JOIN LATERAL (SELECT
  COALESCE(e.lock_dbid, d.database_id, 0) AS dbid,
  pg_catalog.md5(e.lock_type || ' ' || e.lock_entity || ' ' || e.lock_description) AS id,
  ' associatedObjectId=' || e.lock_entity AS entity,
  ' id=lock' || pg_catalog.substring(pg_catalog.md5(e.lock_type || ' ' || e.lock_entity || ' ' || e.lock_description), 1, 9) || ' mode=' || COALESCE((
    SELECT l.mode FROM sys.babelfish_exec_locks() l WHERE l.pid = b.blocker AND l.granted AND l.type = e.lock_type
    AND l.entity = e.lock_entity AND l.description = e.lock_description LIMIT 1), 'X') AS lock) r
WHERE e.running AND w.wait_type IS NOT NULL;
GRANT SELECT ON sys.dm_os_waiting_tasks TO PUBLIC;

CREATE OR REPLACE VIEW sys.dm_os_tasks AS
SELECT
  CAST(sys.babelfish_task_address(e.pid) AS sys.varbinary(8)) AS task_address,
  CAST(CASE WHEN sys.babelfish_request_wait_type(e.lock_mode, e.wait_event_type, e.wait_event) IS NULL THEN 'RUNNING' ELSE 'SUSPENDED' END AS sys.nvarchar(60)) AS task_state,
  CAST(NULL AS int) AS context_switches_count,
  0 AS pending_io_count,
  CAST(0 AS bigint) AS pending_io_byte_count,
  0 AS pending_io_byte_average,
  0 AS scheduler_id,
  e.pid AS session_id,
  0 AS exec_context_id,
  0 AS request_id,
  CAST(sys.babelfish_task_address(e.pid) AS sys.varbinary(8)) AS worker_address,
  CAST('\x0000000000000000'::bytea AS sys.varbinary(8)) AS host_address,
  CAST(NULL AS sys.varbinary(8)) AS parent_task_address,
  CAST(NULL AS sys.nvarchar(3072)) AS task_local_storage
FROM sys.babelfish_exec_status() e
WHERE e.running;
GRANT SELECT ON sys.dm_os_tasks TO PUBLIC;

-- The transactions of the T-SQL sessions: those of BEGIN TRANSACTION, and the
-- ones of a single statement while it runs, which have the name of its command.
CREATE OR REPLACE VIEW sys.dm_tran_active_transactions AS
SELECT
  e.transaction_id AS transaction_id,
  CAST(CASE WHEN (d.trancount > 0 AND NOT e.tran_internal) THEN COALESCE(e.tran_name, 'user_transaction') ELSE e.command END AS sys.nvarchar(32)) AS name,
  CAST(e.xact_start AS sys.datetime) AS transaction_begin_time,
  CASE WHEN (d.trancount > 0 AND NOT e.tran_internal) OR e.written THEN 1 ELSE 2 END AS transaction_type,
  CAST(NULL AS sys.uniqueidentifier) AS transaction_uow,
  2 AS transaction_state,
  0 AS transaction_status,
  CASE WHEN (d.trancount > 0 AND NOT e.tran_internal) THEN 258 WHEN e.written THEN 2 ELSE 0 END AS transaction_status2,
  0 AS dtc_state,
  0 AS dtc_status,
  -1 AS dtc_isolation_level,
  CAST(NULL AS sys.varbinary(128)) AS filestream_transaction_id
FROM sys.babelfish_exec_status() e
JOIN sys.tsql_stat_get_activity('sessions') d ON d.procid = e.pid
WHERE e.transaction_id <> 0 AND e.xact_start IS NOT NULL;
GRANT SELECT ON sys.dm_tran_active_transactions TO PUBLIC;

CREATE OR REPLACE VIEW sys.dm_tran_session_transactions AS
SELECT
  e.pid AS session_id,
  e.transaction_id AS transaction_id,
  CAST(pg_catalog.int8send(e.transaction_id) AS sys.binary(8)) AS transaction_descriptor,
  1 AS enlist_count,
  CAST(CASE WHEN (d.trancount > 0 AND NOT e.tran_internal) THEN 1 ELSE 0 END AS sys.bit) AS is_user_transaction,
  CAST(1 AS sys.bit) AS is_local,
  CAST(0 AS sys.bit) AS is_enlisted,
  CAST(0 AS sys.bit) AS is_bound,
  GREATEST(d.trancount, 1) AS open_transaction_count
FROM sys.babelfish_exec_status() e
JOIN sys.tsql_stat_get_activity('sessions') d ON d.procid = e.pid
WHERE e.transaction_id <> 0 AND ((d.trancount > 0 AND NOT e.tran_internal) OR e.written);
GRANT SELECT ON sys.dm_tran_session_transactions TO PUBLIC;

-- The amount of log of a transaction is not known: PostgreSQL does not count it.
CREATE OR REPLACE VIEW sys.dm_tran_database_transactions AS
SELECT
  e.transaction_id AS transaction_id,
  CAST(d.database_id AS int) AS database_id,
  CAST(CASE WHEN e.written THEN e.xact_start END AS sys.datetime) AS database_transaction_begin_time,
  CASE WHEN (d.trancount > 0 AND NOT e.tran_internal) OR e.written THEN 1 ELSE 2 END AS database_transaction_type,
  CASE WHEN e.written THEN 4 ELSE 3 END AS database_transaction_state,
  CASE WHEN e.written THEN 1 ELSE 0 END AS database_transaction_status,
  256 AS database_transaction_status2,
  CAST(0 AS bigint) AS database_transaction_log_record_count,
  0 AS database_transaction_replicate_record_count,
  CAST(0 AS bigint) AS database_transaction_log_bytes_used,
  CAST(0 AS bigint) AS database_transaction_log_bytes_reserved,
  0 AS database_transaction_log_bytes_used_system,
  0 AS database_transaction_log_bytes_reserved_system,
  CAST(NULL AS numeric(25, 0)) AS database_transaction_begin_lsn,
  CAST(NULL AS numeric(25, 0)) AS database_transaction_last_lsn,
  CAST(NULL AS numeric(25, 0)) AS database_transaction_most_recent_savepoint_lsn,
  CAST(NULL AS numeric(25, 0)) AS database_transaction_commit_lsn,
  CAST(NULL AS numeric(25, 0)) AS database_transaction_last_rollback_lsn,
  CAST(NULL AS numeric(25, 0)) AS database_transaction_next_undo_lsn
FROM sys.babelfish_exec_status() e
JOIN sys.tsql_stat_get_activity('sessions') d ON d.procid = e.pid
WHERE e.transaction_id <> 0;
GRANT SELECT ON sys.dm_tran_database_transactions TO PUBLIC;

-- The sequence numbers are the transaction ids of PostgreSQL.
CREATE OR REPLACE VIEW sys.dm_tran_current_transaction AS
SELECT
  e.transaction_id AS transaction_id,
  CAST(CASE WHEN s.is_snapshot THEN e.snapshot_xmin ELSE 0 END AS bigint) AS transaction_sequence_num,
  CAST(CASE WHEN s.is_snapshot THEN 1 ELSE 0 END AS sys.bit) AS transaction_is_snapshot,
  CAST(CASE WHEN s.is_snapshot THEN e.snapshot_xmin END AS bigint) AS first_snapshot_sequence_num,
  CAST(CAST(pg_catalog.pg_snapshot_xmax(pg_catalog.pg_current_snapshot()) AS text) AS bigint) - 1 AS last_transaction_sequence_num,
  CAST(CAST(pg_catalog.pg_snapshot_xmin(pg_catalog.pg_current_snapshot()) AS text) AS bigint) AS first_useful_sequence_num
FROM sys.babelfish_exec_status() e
JOIN sys.tsql_stat_get_activity('sessions') d ON d.procid = e.pid
CROSS JOIN LATERAL (SELECT (d.trancount > 0 AND NOT e.tran_internal) AND d.transaction_isolation = 5 AS is_snapshot) s
WHERE e.own;
GRANT SELECT ON sys.dm_tran_current_transaction TO PUBLIC;

-- Open transactions that keep old versions of rows from being removed.
CREATE OR REPLACE VIEW sys.dm_tran_active_snapshot_database_transactions AS
SELECT
  e.transaction_id AS transaction_id,
  e.snapshot_xmin AS transaction_sequence_num,
  CAST(NULL AS bigint) AS commit_sequence_num,
  e.pid AS session_id,
  CAST(CASE WHEN d.transaction_isolation = 5 THEN 1 ELSE 0 END AS sys.bit) AS is_snapshot,
  e.snapshot_xmin AS first_snapshot_sequence_num,
  0 AS max_version_chain_traversed,
  CAST(0 AS float) AS average_version_chain_traversed,
  CAST(EXTRACT(EPOCH FROM pg_catalog.clock_timestamp() - e.xact_start) AS bigint) AS elapsed_time_seconds
FROM sys.babelfish_exec_status() e
JOIN sys.tsql_stat_get_activity('sessions') d ON d.procid = e.pid
WHERE e.transaction_id <> 0 AND (d.trancount > 0 AND NOT e.tran_internal) AND e.snapshot_xmin IS NOT NULL;
GRANT SELECT ON sys.dm_tran_active_snapshot_database_transactions TO PUBLIC;

-- One row for each statement that read or changed data. The spills are pages that went
-- to temporary files. Memory grants, threads and columnstores do not exist here.
CREATE OR REPLACE VIEW sys.dm_exec_query_stats AS
SELECT
  CAST(q.sql_handle AS sys.varbinary(64)) AS sql_handle,
  q.statement_start AS statement_start_offset,
  q.statement_end AS statement_end_offset,
  CAST(1 AS bigint) AS plan_generation_num,
  CAST(sys.babelfish_plan_handle(q.sql_handle, q.dbid) AS sys.varbinary(64)) AS plan_handle,
  CAST(q.created AS sys.datetime) AS creation_time,
  CAST(q.last_start AS sys.datetime) AS last_execution_time,
  q.calls AS execution_count,
  q.total_cpu AS total_worker_time,
  q.last_cpu AS last_worker_time,
  q.min_cpu AS min_worker_time,
  q.max_cpu AS max_worker_time,
  q.total_reads AS total_physical_reads,
  q.last_reads AS last_physical_reads,
  q.min_reads AS min_physical_reads,
  q.max_reads AS max_physical_reads,
  q.total_writes AS total_logical_writes,
  q.last_writes AS last_logical_writes,
  q.min_writes AS min_logical_writes,
  q.max_writes AS max_logical_writes,
  q.total_logical_reads AS total_logical_reads,
  q.last_logical_reads AS last_logical_reads,
  q.min_logical_reads AS min_logical_reads,
  q.max_logical_reads AS max_logical_reads,
  CAST(0 AS bigint) AS total_clr_time,
  CAST(0 AS bigint) AS last_clr_time,
  CAST(0 AS bigint) AS min_clr_time,
  CAST(0 AS bigint) AS max_clr_time,
  q.total_elapsed AS total_elapsed_time,
  q.last_elapsed AS last_elapsed_time,
  q.min_elapsed AS min_elapsed_time,
  q.max_elapsed AS max_elapsed_time,
  CAST(q.query_hash AS sys.binary(8)) AS query_hash,
  CAST(NULL AS sys.binary(8)) AS query_plan_hash,
  q.total_rows AS total_rows,
  q.last_rows AS last_rows,
  q.min_rows AS min_rows,
  q.max_rows AS max_rows,
  CAST(NULL AS sys.varbinary(64)) AS statement_sql_handle,
  CAST(NULL AS bigint) AS statement_context_id,
  q.calls AS total_dop,
  CAST(1 AS bigint) AS last_dop,
  CAST(1 AS bigint) AS min_dop,
  CAST(1 AS bigint) AS max_dop,
  CAST(0 AS bigint) AS total_grant_kb,
  CAST(0 AS bigint) AS last_grant_kb,
  CAST(0 AS bigint) AS min_grant_kb,
  CAST(0 AS bigint) AS max_grant_kb,
  CAST(0 AS bigint) AS total_used_grant_kb,
  CAST(0 AS bigint) AS last_used_grant_kb,
  CAST(0 AS bigint) AS min_used_grant_kb,
  CAST(0 AS bigint) AS max_used_grant_kb,
  CAST(0 AS bigint) AS total_ideal_grant_kb,
  CAST(0 AS bigint) AS last_ideal_grant_kb,
  CAST(0 AS bigint) AS min_ideal_grant_kb,
  CAST(0 AS bigint) AS max_ideal_grant_kb,
  CAST(0 AS bigint) AS total_reserved_threads,
  CAST(0 AS bigint) AS last_reserved_threads,
  CAST(0 AS bigint) AS min_reserved_threads,
  CAST(0 AS bigint) AS max_reserved_threads,
  CAST(0 AS bigint) AS total_used_threads,
  CAST(0 AS bigint) AS last_used_threads,
  CAST(0 AS bigint) AS min_used_threads,
  CAST(0 AS bigint) AS max_used_threads,
  CAST(0 AS bigint) AS total_columnstore_segment_reads,
  CAST(0 AS bigint) AS last_columnstore_segment_reads,
  CAST(0 AS bigint) AS min_columnstore_segment_reads,
  CAST(0 AS bigint) AS max_columnstore_segment_reads,
  CAST(0 AS bigint) AS total_columnstore_segment_skips,
  CAST(0 AS bigint) AS last_columnstore_segment_skips,
  CAST(0 AS bigint) AS min_columnstore_segment_skips,
  CAST(0 AS bigint) AS max_columnstore_segment_skips,
  q.total_spills AS total_spills,
  q.last_spills AS last_spills,
  q.min_spills AS min_spills,
  q.max_spills AS max_spills,
  q.total_reads AS total_num_physical_reads,
  q.last_reads AS last_num_physical_reads,
  q.min_reads AS min_num_physical_reads,
  q.max_reads AS max_num_physical_reads,
  CAST(0 AS bigint) AS total_page_server_reads,
  CAST(0 AS bigint) AS last_page_server_reads,
  CAST(0 AS bigint) AS min_page_server_reads,
  CAST(0 AS bigint) AS max_page_server_reads,
  CAST(0 AS bigint) AS total_num_page_server_reads,
  CAST(0 AS bigint) AS last_num_page_server_reads,
  CAST(0 AS bigint) AS min_num_page_server_reads,
  CAST(0 AS bigint) AS max_num_page_server_reads
FROM sys.babelfish_query_stats(false) q;
GRANT SELECT ON sys.dm_exec_query_stats TO PUBLIC;

CREATE OR REPLACE VIEW sys.dm_exec_procedure_stats AS
SELECT
  q.dbid AS database_id,
  q.objid AS object_id,
  CAST('P ' AS sys.bpchar(2)) AS type,
  CAST('SQL_STORED_PROCEDURE' AS sys.nvarchar(60)) AS type_desc,
  CAST(q.sql_handle AS sys.varbinary(64)) AS sql_handle,
  CAST(sys.babelfish_plan_handle(q.sql_handle, q.dbid) AS sys.varbinary(64)) AS plan_handle,
  CAST(q.created AS sys.datetime) AS cached_time,
  CAST(q.last_start AS sys.datetime) AS last_execution_time,
  q.calls AS execution_count,
  q.total_cpu AS total_worker_time,
  q.last_cpu AS last_worker_time,
  q.min_cpu AS min_worker_time,
  q.max_cpu AS max_worker_time,
  q.total_reads AS total_physical_reads,
  q.last_reads AS last_physical_reads,
  q.min_reads AS min_physical_reads,
  q.max_reads AS max_physical_reads,
  q.total_writes AS total_logical_writes,
  q.last_writes AS last_logical_writes,
  q.min_writes AS min_logical_writes,
  q.max_writes AS max_logical_writes,
  q.total_logical_reads AS total_logical_reads,
  q.last_logical_reads AS last_logical_reads,
  q.min_logical_reads AS min_logical_reads,
  q.max_logical_reads AS max_logical_reads,
  q.total_elapsed AS total_elapsed_time,
  q.last_elapsed AS last_elapsed_time,
  q.min_elapsed AS min_elapsed_time,
  q.max_elapsed AS max_elapsed_time,
  q.total_spills AS total_spills,
  q.last_spills AS last_spills,
  q.min_spills AS min_spills,
  q.max_spills AS max_spills,
  q.total_reads AS total_num_physical_reads,
  q.last_reads AS last_num_physical_reads,
  q.min_reads AS min_num_physical_reads,
  q.max_reads AS max_num_physical_reads,
  CAST(0 AS bigint) AS total_page_server_reads,
  CAST(0 AS bigint) AS last_page_server_reads,
  CAST(0 AS bigint) AS min_page_server_reads,
  CAST(0 AS bigint) AS max_page_server_reads,
  CAST(0 AS bigint) AS total_num_page_server_reads,
  CAST(0 AS bigint) AS last_num_page_server_reads,
  CAST(0 AS bigint) AS min_num_page_server_reads,
  CAST(0 AS bigint) AS max_num_page_server_reads
FROM sys.babelfish_query_stats(true) q WHERE q.objid <> 0 AND NOT q.is_trigger;
GRANT SELECT ON sys.dm_exec_procedure_stats TO PUBLIC;

CREATE OR REPLACE VIEW sys.dm_exec_trigger_stats AS
SELECT
  q.dbid AS database_id,
  q.objid AS object_id,
  CAST('TR' AS sys.bpchar(2)) AS type,
  CAST('SQL_TRIGGER' AS sys.nvarchar(60)) AS type_desc,
  CAST(q.sql_handle AS sys.varbinary(64)) AS sql_handle,
  CAST(sys.babelfish_plan_handle(q.sql_handle, q.dbid) AS sys.varbinary(64)) AS plan_handle,
  CAST(q.created AS sys.datetime) AS cached_time,
  CAST(q.last_start AS sys.datetime) AS last_execution_time,
  q.calls AS execution_count,
  q.total_cpu AS total_worker_time,
  q.last_cpu AS last_worker_time,
  q.min_cpu AS min_worker_time,
  q.max_cpu AS max_worker_time,
  q.total_reads AS total_physical_reads,
  q.last_reads AS last_physical_reads,
  q.min_reads AS min_physical_reads,
  q.max_reads AS max_physical_reads,
  q.total_writes AS total_logical_writes,
  q.last_writes AS last_logical_writes,
  q.min_writes AS min_logical_writes,
  q.max_writes AS max_logical_writes,
  q.total_logical_reads AS total_logical_reads,
  q.last_logical_reads AS last_logical_reads,
  q.min_logical_reads AS min_logical_reads,
  q.max_logical_reads AS max_logical_reads,
  q.total_elapsed AS total_elapsed_time,
  q.last_elapsed AS last_elapsed_time,
  q.min_elapsed AS min_elapsed_time,
  q.max_elapsed AS max_elapsed_time,
  q.total_spills AS total_spills,
  q.last_spills AS last_spills,
  q.min_spills AS min_spills,
  q.max_spills AS max_spills,
  q.total_reads AS total_num_physical_reads,
  q.last_reads AS last_num_physical_reads,
  q.min_reads AS min_num_physical_reads,
  q.max_reads AS max_num_physical_reads,
  CAST(0 AS bigint) AS total_page_server_reads,
  CAST(0 AS bigint) AS last_page_server_reads,
  CAST(0 AS bigint) AS min_page_server_reads,
  CAST(0 AS bigint) AS max_page_server_reads,
  CAST(0 AS bigint) AS total_num_page_server_reads,
  CAST(0 AS bigint) AS last_num_page_server_reads,
  CAST(0 AS bigint) AS min_num_page_server_reads,
  CAST(0 AS bigint) AS max_num_page_server_reads
FROM sys.babelfish_query_stats(true) q WHERE q.is_trigger;
GRANT SELECT ON sys.dm_exec_trigger_stats TO PUBLIC;

-- The batches, procedures and triggers that have run. The size is that of the text in
-- pages of 8 KB: how much memory the plans take is not known, and each session has its own.
CREATE OR REPLACE VIEW sys.dm_exec_cached_plans AS
SELECT
  pg_catalog.get_byte(q.sql_handle, 4) * 256 + pg_catalog.get_byte(q.sql_handle, 5) AS bucketid,
  2 AS refcounts,
  CAST(LEAST(q.calls, 2147483647) AS int) AS usecounts,
  (q.text_size / 8192 + 1) * 8192 AS size_in_bytes,
  CAST(pg_catalog.substring(sys.babelfish_plan_handle(q.sql_handle, q.dbid), 3, 8) AS sys.varbinary(8)) AS memory_object_address,
  CAST('Compiled Plan' AS sys.nvarchar(50)) AS cacheobjtype,
  CAST(CASE WHEN q.is_trigger THEN 'Trigger' WHEN q.objid <> 0 THEN 'Proc' WHEN q.has_parameters THEN 'Prepared' ELSE 'Adhoc' END AS sys.nvarchar(20)) AS objtype,
  CAST(sys.babelfish_plan_handle(q.sql_handle, q.dbid) AS sys.varbinary(64)) AS plan_handle,
  2 AS pool_id,
  CAST(NULL AS sys.varbinary(64)) AS parent_plan_handle
FROM sys.babelfish_query_stats(true) q;
GRANT SELECT ON sys.dm_exec_cached_plans TO PUBLIC;

-- sp_who presents the contents of sysprocesses in a human-readable format.
-- With 'postgres' as argument or with optional second argument as 'postgres',
-- active PG connections will also be reported; by default only TDS connections are reported.
CREATE OR REPLACE PROCEDURE sys.sp_who(
	IN "@loginame" sys.sysname DEFAULT NULL,
	IN "@option"   sys.VARCHAR(30) DEFAULT NULL)
LANGUAGE 'pltsql'
AS $$
BEGIN
	SET NOCOUNT ON
	DECLARE @msg sys.VARCHAR(200)
	DECLARE @show_pg BIT = 0
	DECLARE @hide_col sys.VARCHAR(50) 
	
	IF @option IS NOT NULL
	BEGIN
		IF pg_catalog.lower(sys.TRIM(@option)) <> 'postgres' 
		BEGIN
			RAISERROR('Parameter @option can only be ''postgres''', 16, 1)
			RETURN			
		END
	END
	
	-- Take a copy of sysprocesses so that we reference it only once
	SELECT DISTINCT * INTO #sp_who_sysprocesses FROM sys.sysprocesses

	-- The command that each session runs
	SELECT DISTINCT spid AS pid, CAST(sys.RTRIM(cmd) AS sys.VARCHAR(30)) AS query INTO #sp_who_tmp FROM #sp_who_sysprocesses

	-- Get all current connections
	SELECT 
		spid, 
		MAX(blocked) AS blocked, 
		0 AS ecid, 
		CAST('' AS sys.VARCHAR(100)) AS status,
		CAST('' AS sys.VARCHAR(100)) AS loginname,
		CAST('' AS sys.VARCHAR(100)) AS hostname,
		0 AS dbid,
		CAST('' AS sys.VARCHAR(100)) AS cmd,
		0 AS request_id,
		CAST('TDS' AS sys.VARCHAR(20)) AS connection,
		hostprocess
	INTO #sp_who_proc
	FROM #sp_who_sysprocesses
		GROUP BY spid, status, hostprocess
		
	-- Add attributes to each connection
	UPDATE #sp_who_proc
	SET ecid = sp.ecid,
		status = sp.status,
		loginname = sp.loginame,
		hostname = sp.hostname,
		dbid = sp.dbid,
		request_id = sp.request_id
	FROM #sp_who_sysprocesses sp
		WHERE #sp_who_proc.spid = sp.spid				

	-- Identify PG connections: the hostprocess PID comes from the TDS login packet 
	-- and therefore PG connections do not have a value here
	UPDATE #sp_who_proc
	SET connection = 'PostgreSQL'
	WHERE hostprocess IS NULL 

	-- Keep or delete PG connections
	IF (pg_catalog.lower(@loginame) = 'postgres' OR pg_catalog.lower(@option) = 'postgres')
	begin    
		-- Show PG connections; these have dbid = 0
		-- This is a Babelfish-specific enhancement, since PG connections may also be active in the Babelfish DB
		-- and it may be useful to see these displayed
		SET @show_pg = 1
		
		-- blank out the loginame parameter for the tests below
		IF pg_catalog.lower(@loginame) = 'postgres' SET @loginame = NULL
	END
	
	-- By default, do not show the column indicating the connection type since SQL Server does not have this column
	SET @hide_col = 'connection' 
	
	IF (@show_pg = 1) 
	BEGIN
		SET @hide_col = ''
	END
	ELSE 
	BEGIN
		-- Delete PG connections
		DELETE #sp_who_proc
		WHERE dbid = 0
	END
			
	-- Apply filter if specified
	IF (@loginame IS NOT NULL)
	BEGIN
		IF (sys.TRIM(@loginame) = '')
		BEGIN
			-- Raise error
			SET @msg = ''''+@loginame+''' is not a valid login or you do not have permission.'
			RAISERROR(@msg, 16, 1)
			RETURN
		END
		
		IF (sys.ISNUMERIC(@loginame) = 1)
		BEGIN
			-- Remove all connections except the specified one
			DELETE #sp_who_proc
			WHERE spid <> CAST(@loginame AS INT)
		END
		ELSE 
		BEGIN	
			IF (pg_catalog.lower(@loginame) = 'active')
			BEGIN
				-- Remove all idle connections 
				DELETE #sp_who_proc
				WHERE status IN ('sleeping', 'idle')
			END
			ELSE 
			BEGIN
				-- Verify the specified login name exists
				IF (sys.SUSER_ID(@loginame) IS NULL)
				BEGIN
					SET @msg = ''''+@loginame+''' is not a valid login or you do not have permission.'
					RAISERROR(@msg, 16, 1)
					RETURN					
				END
				ELSE 
				BEGIN
					-- Keep only connections for the specified login
					DELETE #sp_who_proc
					WHERE sys.SUSER_ID(loginname) <> sys.SUSER_ID(@loginame)
				END
			END
		END
	END			
			
	-- Create final result set; use DISTINCT since there are usually duplicate rows from the PG catalogs
	SELECT distinct 
		p.spid AS spid, 
		p.ecid AS ecid, 
		CAST(pg_catalog.LEFT(p.status,20) AS sys.VARCHAR(20)) AS status,
		CAST(pg_catalog.LEFT(p.loginname,40) AS sys.VARCHAR(40)) AS loginame,
		CAST(pg_catalog.LEFT(p.hostname,60) AS sys.VARCHAR(60)) AS hostname,
		p.blocked AS blk, 
		CAST(pg_catalog.LEFT(db_name(p.dbid),40) AS sys.VARCHAR(40)) AS dbname,
		CAST(pg_catalog.LEFT(#sp_who_tmp.query,30)as sys.VARCHAR(30)) AS cmd,
		p.request_id AS request_id,
		connection
	INTO #sp_who_tmp2
	FROM #sp_who_proc p, #sp_who_tmp
		WHERE p.spid = #sp_who_tmp.pid
		ORDER BY spid		
	
	-- Patch up remaining cases
	UPDATE #sp_who_tmp2
	SET cmd = 'AWAITING COMMAND'
	WHERE sys.TRIM(ISNULL(cmd,'')) = '' AND status IN ('sleeping', 'idle')
	
	UPDATE #sp_who_tmp2
	SET cmd = 'UNKNOWN'
	WHERE sys.TRIM(cmd) = ''	
	
	-- Format the result set as narrow as possible for readability
	SET @hide_col += ',hostprocess'
	EXECUTE sys.sp_babelfish_autoformat @tab='#sp_who_tmp2', @orderby='ORDER BY spid', @hiddencols=@hide_col, @printrc=0
	RETURN
END	
$$;
GRANT EXECUTE ON PROCEDURE sys.sp_who(IN sys.sysname, IN sys.VARCHAR(30)) TO PUBLIC;

CREATE OR REPLACE PROCEDURE sys.sp_who2(IN "@loginame" sys.sysname DEFAULT NULL)
LANGUAGE 'pltsql'
AS $$
BEGIN
	SET NOCOUNT ON
	DECLARE @spid INT, @login sys.sysname, @active BIT = 0, @msg sys.NVARCHAR(300)

	IF @loginame IS NOT NULL
	BEGIN
		IF pg_catalog.lower(@loginame) = 'active'
			SET @active = 1
		ELSE IF sys.ISNUMERIC(@loginame) = 1
			SET @spid = CAST(@loginame AS INT)
		ELSE IF sys.SUSER_ID(@loginame) IS NOT NULL
			SET @login = @loginame
		ELSE
		BEGIN
			SET @msg = '''' + @loginame + ''' is not a valid login or you do not have permission.'
			RAISERROR(@msg, 16, 1)
			RETURN 1
		END
	END

	SELECT
		CAST(p.spid AS sys.CHAR(5)) AS SPID,
		CAST(CASE WHEN pg_catalog.lower(p.status) = 'sleeping' THEN 'sleeping' ELSE pg_catalog.upper(p.status) END AS sys.VARCHAR(30)) AS Status,
		CAST(sys.RTRIM(p.loginame) AS sys.SYSNAME) AS Login,
		CAST(CASE WHEN sys.RTRIM(p.hostname) = '' THEN '  .' ELSE sys.RTRIM(p.hostname) END AS sys.SYSNAME) AS HostName,
		CAST(CASE p.blocked WHEN 0 THEN '  .' ELSE CAST(p.blocked AS sys.VARCHAR(10)) END AS sys.CHAR(10)) AS BlkBy,
		CAST(sys.DB_NAME(p.dbid) AS sys.SYSNAME) AS DBName,
		CAST(sys.RTRIM(p.cmd) AS sys.VARCHAR(32)) AS Command,
		p.cpu AS CPUTime,
		p.physical_io AS DiskIO,
		CAST(pg_catalog.to_char(CAST(p.last_batch AS pg_catalog.timestamp), 'MM/DD HH24:MI:SS') AS sys.VARCHAR(20)) AS LastBatch,
		CAST(sys.RTRIM(p.program_name) AS sys.SYSNAME) AS ProgramName,
		CAST(p.spid AS sys.CHAR(5)) AS SPID,
		CAST(p.request_id AS sys.CHAR(5)) AS REQUESTID
	FROM sys.sysprocesses p
	WHERE p.dbid <> 0
	AND (@spid IS NULL OR p.spid = @spid)
	AND (@login IS NULL OR sys.RTRIM(p.loginame) = @login)
	AND (@active = 0 OR p.status <> 'sleeping')
	ORDER BY p.spid
	RETURN 0
END
$$;
GRANT EXECUTE ON PROCEDURE sys.sp_who2(IN sys.sysname) TO PUBLIC;

CREATE OR REPLACE PROCEDURE sys.sp_lock(IN "@spid1" INT DEFAULT NULL, IN "@spid2" INT DEFAULT NULL)
LANGUAGE 'pltsql'
AS $$
BEGIN
	SET NOCOUNT ON
	SELECT
		l.request_session_id AS spid,
		CAST(l.resource_database_id AS SMALLINT) AS dbid,
		CAST(l.resource_associated_entity_id AS INT) AS ObjId,
		CAST(CASE l.resource_type WHEN 'KEY' THEN 1 ELSE 0 END AS SMALLINT) AS IndId,
		CAST(CASE l.resource_type
			WHEN 'DATABASE' THEN 'DB'
			WHEN 'PAGE' THEN 'PAG'
			WHEN 'KEY' THEN 'KEY'
			WHEN 'OBJECT' THEN 'TAB'
			WHEN 'RID' THEN 'RID'
			WHEN 'APPLICATION' THEN 'APP'
			WHEN 'METADATA' THEN 'MD'
			ELSE l.resource_type END AS sys.NCHAR(4)) AS Type,
		CAST(l.resource_description AS sys.NCHAR(32)) AS Resource,
		CAST(l.request_mode AS sys.NVARCHAR(8)) AS Mode,
		CAST(l.request_status AS sys.NVARCHAR(5)) AS Status
	FROM sys.dm_tran_locks l
	WHERE @spid1 IS NULL OR l.request_session_id IN (@spid1, @spid2)
	ORDER BY 1, 2, 3, 4, 5, 6
	RETURN 0
END
$$;
GRANT EXECUTE ON PROCEDURE sys.sp_lock(IN INT, IN INT) TO PUBLIC;

-- DBCC OPENTRAN: the oldest transaction that has changed something
CREATE OR REPLACE PROCEDURE sys.babelfish_dbcc_opentran(IN "@db" sys.NVARCHAR(128), IN "@table" INT, IN "@quiet" INT)
LANGUAGE 'pltsql'
AS $$
BEGIN
	SET NOCOUNT ON
	DECLARE @dbid INT = sys.babelfish_dbcc_opentran_db(@db), @spid INT, @name sys.NVARCHAR(32), @start sys.VARCHAR(40), @sid sys.VARCHAR(200), @dbname sys.NVARCHAR(128)

	IF @dbid IS NULL
		RETURN 1
	SET @dbname = sys.DB_NAME(@dbid)
	SELECT TOP (1) @spid = s.session_id, @name = a.name,
		@start = pg_catalog.to_char(CAST(a.transaction_begin_time AS pg_catalog.timestamp), 'Mon') || ' ' ||
			pg_catalog.lpad(pg_catalog.to_char(CAST(a.transaction_begin_time AS pg_catalog.timestamp), 'FMDD'), 2) ||
			pg_catalog.to_char(CAST(a.transaction_begin_time AS pg_catalog.timestamp), ' YYYY ') ||
			pg_catalog.lpad(pg_catalog.to_char(CAST(a.transaction_begin_time AS pg_catalog.timestamp), 'FMHH12:MI:SS:MSAM'), 14),
		@sid = '0x' || pg_catalog.upper(pg_catalog.encode(CAST(x.security_id AS pg_catalog.bytea), 'hex'))
	FROM sys.dm_tran_database_transactions t
	JOIN sys.dm_tran_active_transactions a ON a.transaction_id = t.transaction_id
	JOIN sys.dm_tran_session_transactions s ON s.transaction_id = t.transaction_id
	JOIN sys.dm_exec_sessions x ON x.session_id = s.session_id
	WHERE t.database_id = @dbid AND t.database_transaction_state = 4
	ORDER BY a.transaction_begin_time

	IF @table = 1
		SELECT CAST(c1 AS sys.NVARCHAR(128)) AS [DBCC], CAST(c2 AS sys.NVARCHAR(128)) AS [OPENTRAN]
		FROM (VALUES (1, 'OLDACT_SPID', CAST(@spid AS sys.NVARCHAR(128))), (2, 'OLDACT_UID', '-1'), (3, 'OLDACT_NAME', @name),
			(4, 'OLDACT_RECOVERYUNITID', '0'), (5, 'OLDACT_LSN', '(0:0:0)'), (6, 'OLDACT_STARTTIME', @start), (7, 'OLDACT_SID', @sid)) v(n, c1, c2)
		WHERE @spid IS NOT NULL ORDER BY n
	ELSE IF @quiet = 0 AND @spid IS NULL
		PRINT 'No active open transactions.'
	ELSE IF @quiet = 0
	BEGIN
		PRINT 'Transaction information for database ''' + @dbname + '''.'
		PRINT ''
		PRINT 'Oldest active transaction:'
		PRINT '    SPID (server process ID): ' + CAST(@spid AS sys.VARCHAR(12))
		PRINT '    UID (user ID) : -1'
		PRINT '    Name          : ' + @name
		PRINT '    LSN           : (0:0:0)'
		PRINT '    Start time    : ' + @start
		PRINT '    SID           : ' + @sid
	END
	IF @quiet = 0
		PRINT 'DBCC execution completed. If DBCC printed error messages, contact your system administrator.'
END
$$;
GRANT EXECUTE ON PROCEDURE sys.babelfish_dbcc_opentran(IN sys.NVARCHAR, IN INT, IN INT) TO PUBLIC;

-- end: running work

/* Server state: functions, views and procedures */

/*
 * The state of the server, for the views that monitoring products ask.  The
 * functions of server_stats.c check the rights themselves.
 */
CREATE OR REPLACE FUNCTION sys.babelfish_has_server_state() RETURNS BOOLEAN
AS 'babelfishpg_tsql', 'babelfish_has_server_state' LANGUAGE C STABLE STRICT PARALLEL RESTRICTED;
GRANT EXECUTE ON FUNCTION sys.babelfish_has_server_state() TO PUBLIC;

CREATE OR REPLACE FUNCTION sys.babelfish_require_server_state() RETURNS BOOLEAN
AS 'babelfishpg_tsql', 'babelfish_require_server_state' LANGUAGE C STABLE STRICT PARALLEL RESTRICTED;
GRANT EXECUTE ON FUNCTION sys.babelfish_require_server_state() TO PUBLIC;

CREATE OR REPLACE FUNCTION sys.babelfish_server_state_error(IN number INT, IN arg TEXT) RETURNS INT
AS 'babelfishpg_tsql', 'babelfish_server_state_error' LANGUAGE C VOLATILE STRICT;
GRANT EXECUTE ON FUNCTION sys.babelfish_server_state_error(INT, TEXT) TO PUBLIC;

/* kind 1: size, 2: used, 3: used by sorts and hashes (tempdb) */
CREATE OR REPLACE FUNCTION sys.babelfish_file_pages(IN database_id INT, IN file_id INT, IN kind INT) RETURNS BIGINT
AS 'babelfishpg_tsql', 'babelfish_file_pages' LANGUAGE C STABLE PARALLEL RESTRICTED;
GRANT EXECUTE ON FUNCTION sys.babelfish_file_pages(INT, INT, INT) TO PUBLIC;

CREATE OR REPLACE FUNCTION sys.babelfish_data_directory(IN file_id INT) RETURNS TEXT
AS 'babelfishpg_tsql', 'babelfish_data_directory' LANGUAGE C STABLE STRICT PARALLEL RESTRICTED;
GRANT EXECUTE ON FUNCTION sys.babelfish_data_directory(INT) TO PUBLIC;

CREATE OR REPLACE FUNCTION sys.babelfish_volume(IN file_id INT, OUT mount_point TEXT, OUT total_bytes BIGINT, OUT available_bytes BIGINT)
AS 'babelfishpg_tsql', 'babelfish_volume' LANGUAGE C STABLE STRICT PARALLEL RESTRICTED;
GRANT EXECUTE ON FUNCTION sys.babelfish_volume(INT) TO PUBLIC;

CREATE OR REPLACE FUNCTION sys.babelfish_file_io(
  OUT database_id INT, OUT file_id INT, OUT reads BIGINT, OUT read_bytes BIGINT, OUT read_ms BIGINT,
  OUT writes BIGINT, OUT written_bytes BIGINT, OUT write_ms BIGINT) RETURNS SETOF RECORD
AS 'babelfishpg_tsql', 'babelfish_file_io' LANGUAGE C STABLE STRICT PARALLEL RESTRICTED;
GRANT EXECUTE ON FUNCTION sys.babelfish_file_io() TO PUBLIC;

/*
 * The machine, the memory and the CPU time of the server, one row.  In a container
 * the limits of its cgroup.  All columns are NULL if the login may not see them,
 * and one that the operating system does not tell is NULL.
 */
CREATE OR REPLACE FUNCTION sys.babelfish_os_info(IN max_server_memory INT,
  OUT cpus BIGINT, OUT sockets BIGINT, OUT cores BIGINT, OUT total_kb BIGINT, OUT available_kb BIGINT,
  OUT swap_kb BIGINT, OUT swap_free_kb BIGINT, OUT cache_kb BIGINT, OUT committed_kb BIGINT, OUT target_kb BIGINT,
  OUT buffers_kb BIGINT, OUT user_ms BIGINT, OUT system_ms BIGINT, OUT faults BIGINT, OUT running BIGINT,
  OUT sessions BIGINT, OUT active BIGINT, OUT container BIGINT, OUT uptime_ms BIGINT, OUT pid BIGINT)
AS 'babelfishpg_tsql', 'babelfish_os_info' LANGUAGE C VOLATILE PARALLEL RESTRICTED;
GRANT EXECUTE ON FUNCTION sys.babelfish_os_info(INT) TO PUBLIC;

CREATE OR REPLACE FUNCTION sys.babelfish_buffers(OUT database_id INT, OUT page_id BIGINT, OUT relid BIGINT,
  OUT is_index BOOLEAN, OUT is_main BOOLEAN, OUT is_modified BOOLEAN) RETURNS SETOF RECORD
AS 'babelfishpg_tsql', 'babelfish_buffers' LANGUAGE C VOLATILE STRICT PARALLEL RESTRICTED;
GRANT EXECUTE ON FUNCTION sys.babelfish_buffers() TO PUBLIC;

CREATE OR REPLACE FUNCTION sys.babelfish_ms_since_start() RETURNS BIGINT
AS $$ SELECT CAST(EXTRACT(EPOCH FROM clock_timestamp() - pg_catalog.pg_postmaster_start_time()) * 1000 AS BIGINT) $$
LANGUAGE SQL VOLATILE;
GRANT EXECUTE ON FUNCTION sys.babelfish_ms_since_start() TO PUBLIC;

/* Something like the address of an object: tools only compare them */
CREATE OR REPLACE FUNCTION sys.babelfish_address(IN n BIGINT) RETURNS sys.varbinary(8)
AS $$ SELECT CAST(pg_catalog.int8send(n) AS sys.varbinary(8)) $$
LANGUAGE SQL IMMUTABLE;
GRANT EXECUTE ON FUNCTION sys.babelfish_address(BIGINT) TO PUBLIC;

/* The counters of sys.dm_os_performance_counters that are not those of one database */
CREATE OR REPLACE FUNCTION sys.babelfish_performance_counters(IN max_server_memory INT, IN scans BOOLEAN,
  OUT object_name TEXT, OUT counter_name TEXT, OUT instance_name TEXT, OUT cntr_value BIGINT, OUT cntr_type INT) RETURNS SETOF RECORD
AS 'babelfishpg_tsql', 'babelfish_performance_counters' LANGUAGE C VOLATILE PARALLEL RESTRICTED;
GRANT EXECUTE ON FUNCTION sys.babelfish_performance_counters(INT, BOOLEAN) TO PUBLIC;

CREATE OR REPLACE FUNCTION sys.babelfish_database_counters(OUT database_id INT, OUT transactions BIGINT, OUT write_transactions BIGINT) RETURNS SETOF RECORD
AS 'babelfishpg_tsql', 'babelfish_database_counters' LANGUAGE C VOLATILE STRICT PARALLEL RESTRICTED;
GRANT EXECUTE ON FUNCTION sys.babelfish_database_counters() TO PUBLIC;

/* The waits since the start, as far as they are counted: the name, or the event for sys.babelfish_wait_type */
CREATE OR REPLACE FUNCTION sys.babelfish_wait_counters(OUT wait_type TEXT, OUT wait_event_type TEXT, OUT wait_event TEXT,
  OUT waits BIGINT, OUT wait_ms BIGINT, OUT max_wait_ms BIGINT) RETURNS SETOF RECORD
AS 'babelfishpg_tsql', 'babelfish_wait_counters' LANGUAGE C VOLATILE STRICT PARALLEL RESTRICTED;
GRANT EXECUTE ON FUNCTION sys.babelfish_wait_counters() TO PUBLIC;

/* pg_sleep that counts the time for the wait type WAITFOR */
CREATE OR REPLACE FUNCTION sys.babelfish_waitfor_sleep(IN seconds FLOAT8, IN is_first BOOLEAN) RETURNS BOOLEAN
AS 'babelfishpg_tsql', 'babelfish_waitfor_sleep' LANGUAGE C VOLATILE STRICT;
GRANT EXECUTE ON FUNCTION sys.babelfish_waitfor_sleep(FLOAT8, BOOLEAN) TO PUBLIC;



/* The pages in tempdb that each session has now */
CREATE OR REPLACE FUNCTION sys.babelfish_session_space(OUT session_id INT, OUT user_pages BIGINT, OUT internal_pages BIGINT) RETURNS SETOF RECORD
AS 'babelfishpg_tsql', 'babelfish_session_space' LANGUAGE C VOLATILE STRICT PARALLEL RESTRICTED;
GRANT EXECUTE ON FUNCTION sys.babelfish_session_space() TO PUBLIC;

DO $$
BEGIN
    ALTER VIEW sys.database_files RENAME TO database_files_deprecated_in_6_1_0;
EXCEPTION WHEN undefined_table THEN
    NULL;
END;
$$;

DO $$
BEGIN
    ALTER VIEW sys.master_files RENAME TO master_files_deprecated_in_6_1_0;
EXCEPTION WHEN undefined_table THEN
    NULL;
END;
$$;

DO $$
BEGIN
    ALTER VIEW sys.dm_os_sys_info RENAME TO dm_os_sys_info_deprecated_in_6_1_0;
EXCEPTION WHEN undefined_table THEN
    NULL;
END;
$$;

/*
 * Files and space.
 *
 * Each database has a data file and a log file here.  Neither exists: the tables
 * and indexes of all databases are files of their own in one directory, and there
 * is one WAL for all.  The size of the data file is the sum of the tables and
 * indexes of the database, that of the log file is the WAL.  The directory in
 * physical_name is the real one, the file name only has the form that tools
 * expect.  See babelfish_file_pages in server_stats.c for the used part.
 */
CREATE OR REPLACE VIEW sys.babelfish_files AS
SELECT
  CAST(d.database_id AS INT) AS database_id,
  CAST(f.file_id AS INT) AS file_id,
  CAST(CASE f.file_id
    WHEN 1 THEN CASE d.name WHEN 'tempdb' THEN 'tempdev' WHEN 'msdb' THEN 'MSDBData' ELSE d.name END
    ELSE CASE d.name WHEN 'master' THEN 'mastlog' WHEN 'tempdb' THEN 'templog' WHEN 'msdb' THEN 'MSDBLog' ELSE d.name || '_log' END
  END AS sys.SYSNAME) AS name,
  CAST(sys.babelfish_data_directory(f.file_id) || '/' || CASE f.file_id
    WHEN 1 THEN CASE d.name WHEN 'msdb' THEN 'MSDBData' ELSE d.name END || '.mdf'
    ELSE CASE d.name WHEN 'master' THEN 'mastlog' WHEN 'tempdb' THEN 'templog' WHEN 'msdb' THEN 'MSDBLog' ELSE d.name || '_log' END || '.ldf'
  END AS sys.NVARCHAR(260)) AS physical_name,
  CAST(CASE WHEN d.database_id > 4 THEN pg_catalog.md5('file:' || d.name || ':' || f.file_id) END AS sys.UNIQUEIDENTIFIER) AS file_guid,
  /* NULL for the log if the login may not see it: PostgreSQL does not tell everybody either */
  CAST(sys.babelfish_file_pages(d.database_id, f.file_id, 1) AS INT) AS size
FROM (SELECT CAST(s.name AS TEXT) AS name, CAST(sys.db_id(s.name) AS INT) AS database_id FROM sys.babelfish_sysdatabases s) d
CROSS JOIN (VALUES (1), (2)) f(file_id);
GRANT SELECT ON sys.babelfish_files TO PUBLIC;

CREATE OR REPLACE VIEW sys.database_files
AS
SELECT
  f.file_id,
  f.file_guid,
  CAST(f.file_id - 1 AS sys.TINYINT) AS type,
  CAST(CASE f.file_id WHEN 1 THEN 'ROWS' ELSE 'LOG' END AS sys.NVARCHAR(60)) AS type_desc,
  CAST(CASE f.file_id WHEN 1 THEN 1 ELSE 0 END AS INT) AS data_space_id,
  f.name,
  f.physical_name,
  CAST(0 AS sys.TINYINT) AS state,
  CAST('ONLINE' AS sys.NVARCHAR(60)) AS state_desc,
  f.size,
  /* without a limit, in steps of 64 MB: what SQL Server does by default */
  CAST(-1 AS INT) AS max_size,
  CAST(8192 AS INT) AS growth,
  CAST(0 AS sys.BIT) AS is_media_read_only,
  CAST(0 AS sys.BIT) AS is_read_only,
  CAST(0 AS sys.BIT) AS is_sparse,
  CAST(0 AS sys.BIT) AS is_percent_growth,
  CAST(0 AS sys.BIT) AS is_name_reserved,
  CAST(0 AS sys.BIT) AS is_persistent_log_buffer,
  CAST(NULL AS NUMERIC(25,0)) AS create_lsn,
  CAST(NULL AS NUMERIC(25,0)) AS drop_lsn,
  CAST(NULL AS NUMERIC(25,0)) AS read_only_lsn,
  CAST(NULL AS NUMERIC(25,0)) AS read_write_lsn,
  CAST(NULL AS NUMERIC(25,0)) AS differential_base_lsn,
  CAST(NULL AS sys.UNIQUEIDENTIFIER) AS differential_base_guid,
  CAST(NULL AS sys.DATETIME) AS differential_base_time,
  CAST(NULL AS NUMERIC(25,0)) AS redo_start_lsn,
  CAST(NULL AS sys.UNIQUEIDENTIFIER) AS redo_start_fork_guid,
  CAST(NULL AS NUMERIC(25,0)) AS redo_target_lsn,
  CAST(NULL AS sys.UNIQUEIDENTIFIER) AS redo_target_fork_guid,
  CAST(NULL AS NUMERIC(25,0)) AS backup_lsn
FROM sys.babelfish_files f
WHERE f.database_id = sys.db_id();
GRANT SELECT ON sys.database_files TO PUBLIC;

/* a login without VIEW ANY DEFINITION sees no rows on SQL Server */
CREATE OR REPLACE VIEW sys.master_files
AS
SELECT
  f.database_id,
  f.file_id,
  f.file_guid,
  CAST(f.file_id - 1 AS sys.TINYINT) AS type,
  CAST(CASE f.file_id WHEN 1 THEN 'ROWS' ELSE 'LOG' END AS sys.NVARCHAR(60)) AS type_desc,
  CAST(CASE f.file_id WHEN 1 THEN 1 ELSE 0 END AS INT) AS data_space_id,
  f.name,
  f.physical_name,
  CAST(0 AS sys.TINYINT) AS state,
  CAST('ONLINE' AS sys.NVARCHAR(60)) AS state_desc,
  f.size,
  CAST(-1 AS INT) AS max_size,
  CAST(8192 AS INT) AS growth,
  CAST(0 AS sys.BIT) AS is_media_read_only,
  CAST(0 AS sys.BIT) AS is_read_only,
  CAST(0 AS sys.BIT) AS is_sparse,
  CAST(0 AS sys.BIT) AS is_percent_growth,
  CAST(0 AS sys.BIT) AS is_name_reserved,
  CAST(0 AS sys.BIT) AS is_persistent_log_buffer,
  CAST(NULL AS NUMERIC(25,0)) AS create_lsn,
  CAST(NULL AS NUMERIC(25,0)) AS drop_lsn,
  CAST(NULL AS NUMERIC(25,0)) AS read_only_lsn,
  CAST(NULL AS NUMERIC(25,0)) AS read_write_lsn,
  CAST(NULL AS NUMERIC(25,0)) AS differential_base_lsn,
  CAST(NULL AS sys.UNIQUEIDENTIFIER) AS differential_base_guid,
  CAST(NULL AS sys.DATETIME) AS differential_base_time,
  CAST(NULL AS NUMERIC(25,0)) AS redo_start_lsn,
  CAST(NULL AS sys.UNIQUEIDENTIFIER) AS redo_start_fork_guid,
  CAST(NULL AS NUMERIC(25,0)) AS redo_target_lsn,
  CAST(NULL AS sys.UNIQUEIDENTIFIER) AS redo_target_fork_guid,
  CAST(NULL AS NUMERIC(25,0)) AS backup_lsn,
  CAST(NULL AS INT) AS credential_id
FROM sys.babelfish_files f
WHERE sys.babelfish_has_server_state();
GRANT SELECT ON sys.master_files TO PUBLIC;

CREATE OR REPLACE VIEW sys.sysfiles
AS
SELECT
  CAST(f.file_id AS SMALLINT) AS fileid,
  CAST(CASE f.file_id WHEN 1 THEN 1 ELSE 0 END AS SMALLINT) AS groupid,
  f.size,
  CAST(-1 AS INT) AS maxsize,
  CAST(8192 AS INT) AS growth,
  CAST(CASE f.file_id WHEN 1 THEN 2 ELSE 66 END AS INT) AS status,
  CAST(0 AS INT) AS perf,
  f.name,
  f.physical_name AS filename
FROM sys.babelfish_files f
WHERE f.database_id = sys.db_id();
GRANT SELECT ON sys.sysfiles TO PUBLIC;

CREATE OR REPLACE VIEW sys.sysaltfiles
AS
SELECT
  CAST(f.file_id AS SMALLINT) AS fileid,
  CAST(CASE f.file_id WHEN 1 THEN 1 ELSE 0 END AS SMALLINT) AS groupid,
  f.size,
  CAST(-1 AS INT) AS maxsize,
  CAST(8192 AS INT) AS growth,
  CAST(CASE f.file_id WHEN 1 THEN 2 ELSE 66 END AS INT) AS status,
  CAST(0 AS INT) AS perf,
  CAST(f.database_id AS SMALLINT) AS dbid,
  f.name,
  f.physical_name AS filename
FROM sys.babelfish_files f
WHERE sys.babelfish_has_server_state();
GRANT SELECT ON sys.sysaltfiles TO PUBLIC;

/*
 * There is no free space in the file: it is as large as what is in it, and grows
 * by itself.  A 0 would be an alarm "tempdb is full", so it is NULL.
 */
CREATE OR REPLACE VIEW sys.dm_db_file_space_usage
AS
SELECT
  CAST(f.database_id AS INT) AS database_id,
  CAST(1 AS SMALLINT) AS file_id,
  CAST(1 AS SMALLINT) AS filegroup_id,
  CAST(sys.babelfish_file_pages(f.database_id, 1, 1) AS BIGINT) AS total_page_count,
  CAST(sys.babelfish_file_pages(f.database_id, 1, 2) AS BIGINT) AS allocated_extent_page_count,
  CAST(NULL AS BIGINT) AS unallocated_extent_page_count,
  CAST(CASE WHEN f.database_id = 2 THEN 0 END AS BIGINT) AS version_store_reserved_page_count,
  CAST(CASE WHEN f.database_id = 2 THEN sys.babelfish_file_pages(2, 1, 2) - sys.babelfish_file_pages(2, 1, 3) END AS BIGINT) AS user_object_reserved_page_count,
  CAST(CASE WHEN f.database_id = 2 THEN sys.babelfish_file_pages(2, 1, 3) END AS BIGINT) AS internal_object_reserved_page_count,
  CAST(0 AS BIGINT) AS mixed_extent_page_count,
  CAST(0 AS BIGINT) AS modified_extent_page_count
FROM (SELECT CAST(sys.db_id() AS INT) AS database_id) f
WHERE sys.babelfish_require_server_state();
GRANT SELECT ON sys.dm_db_file_space_usage TO PUBLIC;

CREATE OR REPLACE VIEW sys.dm_db_log_space_usage
AS
SELECT
  CAST(sys.db_id() AS INT) AS database_id,
  CAST(l.size * 8192 AS BIGINT) AS total_log_size_in_bytes,
  CAST(l.used * 8192 AS BIGINT) AS used_log_space_in_bytes,
  CAST(CAST(l.used AS FLOAT8) * CAST(100 AS FLOAT8) / CAST(l.size AS FLOAT8) AS REAL) AS used_log_space_in_percent,
  CAST(0 AS BIGINT) AS log_space_in_bytes_since_last_backup
FROM (SELECT sys.babelfish_file_pages(1, 2, 1) AS size, sys.babelfish_file_pages(1, 2, 2) AS used
      WHERE sys.babelfish_require_server_state()) l;
GRANT SELECT ON sys.dm_db_log_space_usage TO PUBLIC;

/*
 * A read or write is one of 8 KB here.  The time is what the sessions waited for
 * it; nothing is queued in the server.
 */
CREATE OR REPLACE FUNCTION sys.dm_io_virtual_file_stats(IN p_database_id INT, IN p_file_id INT)
RETURNS TABLE (
  database_id SMALLINT, file_id SMALLINT, sample_ms BIGINT,
  num_of_reads BIGINT, num_of_bytes_read BIGINT, io_stall_read_ms BIGINT, io_stall_queued_read_ms BIGINT,
  num_of_writes BIGINT, num_of_bytes_written BIGINT, io_stall_write_ms BIGINT, io_stall_queued_write_ms BIGINT,
  io_stall BIGINT, size_on_disk_bytes BIGINT, file_handle sys.VARBINARY(8),
  num_of_pushed_reads BIGINT, num_of_pushed_bytes_returned BIGINT)
AS $$
SELECT
  CAST(f.database_id AS SMALLINT),
  CAST(f.file_id AS SMALLINT),
  CAST(EXTRACT(EPOCH FROM pg_catalog.clock_timestamp() - pg_catalog.pg_postmaster_start_time()) * 1000 AS BIGINT),
  COALESCE(io.reads, 0),
  COALESCE(io.read_bytes, 0),
  COALESCE(io.read_ms, 0),
  CAST(0 AS BIGINT),
  COALESCE(io.writes, 0),
  COALESCE(io.written_bytes, 0),
  COALESCE(io.write_ms, 0),
  CAST(0 AS BIGINT),
  COALESCE(io.read_ms + io.write_ms, 0),
  sys.babelfish_file_pages(f.database_id, f.file_id, 1) * 8192,
  CAST(CAST(0 AS BIGINT) AS sys.VARBINARY(8)),
  CAST(0 AS BIGINT),
  CAST(0 AS BIGINT)
FROM (SELECT CAST(sys.db_id(s.name) AS INT) AS database_id, v.file_id
      FROM sys.babelfish_sysdatabases s CROSS JOIN (VALUES (1), (2)) v(file_id)) f
LEFT JOIN sys.babelfish_file_io() io ON io.database_id = f.database_id AND io.file_id = f.file_id
WHERE sys.babelfish_require_server_state()
  AND (p_database_id IS NULL OR f.database_id = p_database_id) AND (p_file_id IS NULL OR f.file_id = p_file_id);
$$ LANGUAGE SQL STABLE;
GRANT EXECUTE ON FUNCTION sys.dm_io_virtual_file_stats(INT, INT) TO PUBLIC;

CREATE OR REPLACE FUNCTION sys.dm_os_volume_stats(IN p_database_id INT, IN p_file_id INT)
RETURNS TABLE (
  database_id INT, file_id INT, volume_mount_point sys.NVARCHAR(256), volume_id sys.NVARCHAR(256),
  logical_volume_name sys.NVARCHAR(256), file_system_type sys.NVARCHAR(256), total_bytes BIGINT, available_bytes BIGINT,
  supports_compression sys.TINYINT, supports_alternate_streams sys.TINYINT, supports_sparse_files sys.TINYINT,
  is_read_only sys.TINYINT, is_compressed sys.TINYINT, incurs_seek_penalty sys.TINYINT)
AS $$
SELECT
  p_database_id, p_file_id,
  CAST(v.mount_point AS sys.NVARCHAR(256)),
  CAST(NULL AS sys.NVARCHAR(256)),
  CAST(NULL AS sys.NVARCHAR(256)),
  CAST(NULL AS sys.NVARCHAR(256)),
  v.total_bytes,
  v.available_bytes,
  CAST(NULL AS sys.TINYINT),
  CAST(NULL AS sys.TINYINT),
  CAST(NULL AS sys.TINYINT),
  CAST(NULL AS sys.TINYINT),
  CAST(NULL AS sys.TINYINT),
  CAST(NULL AS sys.TINYINT)
FROM sys.babelfish_volume(p_file_id) v
WHERE sys.babelfish_require_server_state() AND p_file_id IN (1, 2)
  AND EXISTS (SELECT 1 FROM sys.babelfish_sysdatabases s WHERE sys.db_id(s.name) = p_database_id);
$$ LANGUAGE SQL STABLE;
GRANT EXECUTE ON FUNCTION sys.dm_os_volume_stats(INT, INT) TO PUBLIC;

CREATE OR REPLACE FUNCTION sys.fileproperty(IN file_name sys.NVARCHAR(128), IN property sys.NVARCHAR(128))
RETURNS INT
AS $$
SELECT CAST(CASE pg_catalog.lower(pg_catalog.rtrim(CAST(property AS TEXT)))
    WHEN 'spaceused' THEN sys.babelfish_file_pages(f.database_id, f.file_id, 2)
    WHEN 'isreadonly' THEN 0
    WHEN 'isprimaryfile' THEN 2 - f.file_id
    WHEN 'islogfile' THEN f.file_id - 1
  END AS INT)
FROM sys.babelfish_files f
WHERE f.database_id = sys.db_id()
  AND pg_catalog.lower(CAST(f.name AS TEXT)) = pg_catalog.lower(pg_catalog.rtrim(CAST(file_name AS TEXT)));
$$ LANGUAGE SQL STABLE STRICT;
GRANT EXECUTE ON FUNCTION sys.fileproperty(sys.NVARCHAR, sys.NVARCHAR) TO PUBLIC;

CREATE OR REPLACE FUNCTION sys.file_idex(IN file_name sys.NVARCHAR(128))
RETURNS INT
AS $$
SELECT f.file_id FROM sys.babelfish_files f
WHERE f.database_id = sys.db_id()
  AND pg_catalog.lower(CAST(f.name AS TEXT)) = pg_catalog.lower(pg_catalog.rtrim(CAST(file_name AS TEXT)));
$$ LANGUAGE SQL STABLE STRICT;
GRANT EXECUTE ON FUNCTION sys.file_idex(sys.NVARCHAR) TO PUBLIC;

CREATE OR REPLACE FUNCTION sys.file_id(IN file_name sys.NVARCHAR(128))
RETURNS SMALLINT
AS $$
SELECT CAST(sys.file_idex(file_name) AS SMALLINT);
$$ LANGUAGE SQL STABLE STRICT;
GRANT EXECUTE ON FUNCTION sys.file_id(sys.NVARCHAR) TO PUBLIC;

CREATE OR REPLACE FUNCTION sys.file_name(IN file_id INT)
RETURNS sys.NVARCHAR(128)
AS $$
SELECT CAST(f.name AS sys.NVARCHAR(128)) FROM sys.babelfish_files f
WHERE f.database_id = sys.db_id() AND f.file_id = file_name.file_id;
$$ LANGUAGE SQL STABLE STRICT;
GRANT EXECUTE ON FUNCTION sys.file_name(INT) TO PUBLIC;

/* max server memory of sp_configure in MB */
CREATE OR REPLACE FUNCTION sys.babelfish_max_server_memory() RETURNS INT
AS $$ SELECT CAST(value_in_use AS INT) FROM sys.babelfish_configurations WHERE configuration_id = 1544 $$
LANGUAGE SQL STABLE SECURITY DEFINER SET search_path = sys, pg_catalog;
GRANT EXECUTE ON FUNCTION sys.babelfish_max_server_memory() TO PUBLIC;

/*
 * Everybody may read this one, as before.  Who may not see the state of the server
 * gets 0 for the machine and the memory; ms_ticks then begins at the start of the
 * server, and not at that of the machine.
 *
 * cpu_ticks is a clock of 1 GHz: tools divide it by ms_ticks.
 */
CREATE OR REPLACE VIEW sys.dm_os_sys_info AS
SELECT
  CAST(COALESCE(i.uptime_ms, sys.babelfish_ms_since_start()) * 1000000 AS BIGINT) AS cpu_ticks,
  CAST(COALESCE(i.uptime_ms, sys.babelfish_ms_since_start()) AS BIGINT) AS ms_ticks,
  CAST(COALESCE(i.cpus, 0) AS INT) AS cpu_count,
  CAST(COALESCE((i.cpus + i.sockets - 1) / i.sockets, 0) AS INT) AS hyperthread_ratio,
  CAST(COALESCE(i.total_kb, 0) AS BIGINT) AS physical_memory_kb,
  CAST(68719476672 AS BIGINT) AS virtual_memory_kb,
  CAST(COALESCE(i.committed_kb, 0) AS BIGINT) AS committed_kb,
  CAST(COALESCE(i.target_kb, 0) AS BIGINT) AS committed_target_kb,
  CAST(COALESCE(i.target_kb, 0) AS BIGINT) AS visible_target_kb,
  CAST(2093056 AS INT) AS stack_size_in_bytes,
  CAST(4 AS BIGINT) AS os_quantum,
  CAST(5 AS INT) AS os_error_mode,
  CAST(NULL AS INT) AS os_priority_class,
  CAST(COALESCE(CAST(pg_catalog.current_setting('max_connections') AS INT), 0) AS INT) AS max_workers_count,
  CAST(COALESCE(i.cpus, 0) AS INT) AS scheduler_count,
  CAST(COALESCE(i.cpus, 0) AS INT) AS scheduler_total_count,
  CAST(0 AS INT) AS deadlock_monitor_serial_number,
  CAST(GREATEST(COALESCE(i.uptime_ms, sys.babelfish_ms_since_start()) - sys.babelfish_ms_since_start(), 0) AS BIGINT) AS sqlserver_start_time_ms_ticks,
  CAST(pg_catalog.pg_postmaster_start_time() AS sys.datetime) AS sqlserver_start_time,
  CAST(2 AS INT) AS affinity_type,
  CAST('AUTO' AS sys.nvarchar(60)) AS affinity_type_desc,
  CAST(COALESCE(i.system_ms, 0) AS BIGINT) AS process_kernel_time_ms,
  CAST(COALESCE(i.user_ms, 0) AS BIGINT) AS process_user_time_ms,
  CAST(0 AS INT) AS time_source,
  CAST('QUERY_PERFORMANCE_COUNTER' AS sys.nvarchar(60)) AS time_source_desc,
  CAST(0 AS INT) AS virtual_machine_type,
  CAST('NONE' AS sys.nvarchar(60)) AS virtual_machine_type_desc,
  CAST(0 AS INT) AS softnuma_configuration,
  CAST('OFF' AS sys.nvarchar(60)) AS softnuma_configuration_desc,
  CAST('{}' AS sys.nvarchar(3072)) AS process_physical_affinity,
  CAST(1 AS INT) AS sql_memory_model,
  CAST('CONVENTIONAL' AS sys.nvarchar(60)) AS sql_memory_model_desc,
  CAST(COALESCE(i.sockets, 0) AS INT) AS socket_count,
  CAST(COALESCE(i.cores, 0) AS INT) AS cores_per_socket,
  CAST(1 AS INT) AS numa_node_count,
  CAST(COALESCE(i.container, 0) AS INT) AS container_type,
  CAST(CASE WHEN i.container = 1 THEN 'LINUX CONTAINER' ELSE 'NONE' END AS sys.nvarchar(60)) AS container_type_desc
FROM sys.babelfish_os_info(sys.babelfish_max_server_memory()) i;
GRANT SELECT ON sys.dm_os_sys_info TO PUBLIC;

/*
 * The memory of the machine, in a container that of its cgroup.  What the cache of
 * files has is available, as the kernel gives it back at once.
 */
CREATE OR REPLACE VIEW sys.dm_os_sys_memory AS
SELECT
  CAST(i.total_kb AS BIGINT) AS total_physical_memory_kb,
  CAST(i.available_kb AS BIGINT) AS available_physical_memory_kb,
  CAST(i.total_kb + i.swap_kb AS BIGINT) AS total_page_file_kb,
  CAST(i.available_kb + i.swap_free_kb AS BIGINT) AS available_page_file_kb,
  CAST(COALESCE(i.cache_kb, 0) AS BIGINT) AS system_cache_kb,
  CAST(0 AS BIGINT) AS kernel_paged_pool_kb,
  CAST(0 AS BIGINT) AS kernel_nonpaged_pool_kb,
  CAST(CASE WHEN i.available_kb >= i.total_kb / 20 THEN 1 ELSE 0 END AS sys.bit) AS system_high_memory_signal_state,
  CAST(CASE WHEN i.available_kb < i.total_kb / 50 THEN 1 ELSE 0 END AS sys.bit) AS system_low_memory_signal_state,
  CAST(CASE WHEN i.available_kb < i.total_kb / 50 THEN 'Available physical memory is low'
    WHEN i.available_kb >= i.total_kb / 20 THEN 'Available physical memory is high' ELSE 'Physical memory usage is steady' END AS sys.nvarchar(256)) AS system_memory_state_desc
FROM sys.babelfish_os_info(sys.babelfish_max_server_memory()) i
WHERE sys.babelfish_require_server_state();
GRANT SELECT ON sys.dm_os_sys_memory TO PUBLIC;

/*
 * All processes of the server together: the shared memory as far as it is in use, and
 * what each process has for itself.
 */
CREATE OR REPLACE VIEW sys.dm_os_process_memory AS
SELECT
  CAST(i.committed_kb AS BIGINT) AS physical_memory_in_use_kb,
  CAST(0 AS BIGINT) AS large_page_allocations_kb,
  CAST(0 AS BIGINT) AS locked_page_allocations_kb,
  CAST(68719476672 AS BIGINT) AS total_virtual_address_space_kb,
  CAST(i.target_kb AS BIGINT) AS virtual_address_space_reserved_kb,
  CAST(i.committed_kb AS BIGINT) AS virtual_address_space_committed_kb,
  CAST(68719476672 - i.target_kb AS BIGINT) AS virtual_address_space_available_kb,
  CAST(i.faults AS BIGINT) AS page_fault_count,
  CAST(100 AS INT) AS memory_utilization_percentage,
  CAST(i.available_kb + i.swap_free_kb AS BIGINT) AS available_commit_limit_kb,
  CAST(0 AS sys.bit) AS process_physical_memory_low,
  CAST(0 AS sys.bit) AS process_virtual_memory_low
FROM sys.babelfish_os_info(sys.babelfish_max_server_memory()) i
WHERE sys.babelfish_require_server_state();
GRANT SELECT ON sys.dm_os_process_memory TO PUBLIC;

/*
 * One scheduler for each CPU that the server may use.  The operating system moves the
 * processes between them, so what is known of all together is divided equally.  A
 * task is runnable here if more processes want to run than there are CPUs.
 */
CREATE OR REPLACE VIEW sys.dm_os_schedulers AS
SELECT
  CAST(sys.babelfish_address(4096 + s.n) AS sys.varbinary(8)) AS scheduler_address,
  CAST(0 AS INT) AS parent_node_id,
  CAST(s.n AS INT) AS scheduler_id,
  CAST(s.n AS INT) AS cpu_id,
  CAST('VISIBLE ONLINE' AS sys.nvarchar(60)) AS status,
  CAST(1 AS sys.bit) AS is_online,
  CAST(CASE WHEN s.n < i.running THEN 0 ELSE 1 END AS sys.bit) AS is_idle,
  CAST(0 AS INT) AS preemptive_switches_count,
  CAST(0 AS INT) AS context_switches_count,
  CAST(0 AS INT) AS idle_switches_count,
  CAST(i.sessions / i.cpus + CASE WHEN s.n < i.sessions % i.cpus THEN 1 ELSE 0 END AS INT) AS current_tasks_count,
  CAST(GREATEST(i.running - i.cpus, 0) / i.cpus + CASE WHEN s.n < GREATEST(i.running - i.cpus, 0) % i.cpus THEN 1 ELSE 0 END AS INT) AS runnable_tasks_count,
  CAST(i.sessions / i.cpus + CASE WHEN s.n < i.sessions % i.cpus THEN 1 ELSE 0 END AS INT) AS current_workers_count,
  CAST(i.active / i.cpus + CASE WHEN s.n < i.active % i.cpus THEN 1 ELSE 0 END AS INT) AS active_workers_count,
  CAST(0 AS BIGINT) AS work_queue_count,
  CAST(0 AS INT) AS pending_disk_io_count,
  CAST(0 AS INT) AS queued_disk_io_count,
  CAST(i.active / i.cpus + CASE WHEN s.n < i.active % i.cpus THEN 1 ELSE 0 END AS INT) AS load_factor,
  CAST(0 AS INT) AS yield_count,
  CAST(i.uptime_ms AS BIGINT) AS last_timer_activity,
  CAST(0 AS sys.bit) AS failed_to_create_worker,
  CAST(NULL AS sys.varbinary(8)) AS active_worker_address,
  CAST(sys.babelfish_address(4096 + s.n) AS sys.varbinary(8)) AS memory_object_address,
  CAST(sys.babelfish_address(4096 + s.n) AS sys.varbinary(8)) AS task_memory_object_address,
  CAST(4000 AS BIGINT) AS quantum_length_us,
  CAST((i.user_ms + i.system_ms) / i.cpus AS BIGINT) AS total_cpu_usage_ms,
  CAST(NULL AS BIGINT) AS total_cpu_idle_capped_ms,
  CAST(0 AS BIGINT) AS total_scheduler_delay_ms,
  CAST(CAST(pg_catalog.current_setting('max_connections') AS BIGINT) / i.cpus AS INT) AS ideal_workers_limit,
  CAST(0 AS INT) AS total_enqueued_tasks
FROM sys.babelfish_os_info(sys.babelfish_max_server_memory()) i
CROSS JOIN LATERAL pg_catalog.generate_series(0, CAST(i.cpus AS INT) - 1) AS s(n)
WHERE sys.babelfish_require_server_state();
GRANT SELECT ON sys.dm_os_schedulers TO PUBLIC;

CREATE OR REPLACE VIEW sys.dm_os_nodes AS
SELECT
  CAST(0 AS SMALLINT) AS node_id,
  CAST('ONLINE' AS sys.nvarchar(256)) AS node_state_desc,
  CAST(sys.babelfish_address(8192) AS sys.varbinary(8)) AS memory_object_address,
  CAST(sys.babelfish_address(8192) AS sys.varbinary(8)) AS memory_clerk_address,
  CAST(NULL AS sys.varbinary(8)) AS io_completion_worker_address,
  CAST(0 AS SMALLINT) AS memory_node_id,
  CAST(CASE WHEN i.cpus < 63 THEN (CAST(1 AS BIGINT) << CAST(i.cpus AS INT)) - 1 ELSE -1 END AS BIGINT) AS cpu_affinity_mask,
  CAST(i.cpus AS SMALLINT) AS online_scheduler_count,
  CAST(GREATEST(i.cpus - i.running, 0) AS SMALLINT) AS idle_scheduler_count,
  CAST(i.active AS INT) AS active_worker_count,
  CAST(i.active / i.cpus AS INT) AS avg_load_balance,
  CAST(0 AS BIGINT) AS timer_task_affinity_mask,
  CAST(0 AS BIGINT) AS permanent_task_affinity_mask,
  CAST(0 AS sys.bit) AS resource_monitor_state,
  CAST(CASE WHEN i.cpus < 63 THEN (CAST(1 AS BIGINT) << CAST(i.cpus AS INT)) - 1 ELSE -1 END AS BIGINT) AS online_scheduler_mask,
  CAST(0 AS SMALLINT) AS processor_group,
  CAST(i.cpus AS INT) AS cpu_count,
  CAST(0 AS BIGINT) AS cached_tasks,
  CAST(0 AS BIGINT) AS cached_tasks_reused,
  CAST(0 AS BIGINT) AS cached_tasks_removed
FROM sys.babelfish_os_info(sys.babelfish_max_server_memory()) i
WHERE sys.babelfish_require_server_state();
GRANT SELECT ON sys.dm_os_nodes TO PUBLIC;

/*
 * Empty as on SQL Server for Linux.
 */
CREATE OR REPLACE VIEW sys.dm_os_windows_info AS
SELECT
  CAST('' AS sys.nvarchar(256)) AS windows_release,
  CAST('' AS sys.nvarchar(256)) AS windows_service_pack_level,
  CAST(NULL AS INT) AS windows_sku,
  CAST(0 AS INT) AS os_language_version
WHERE sys.babelfish_require_server_state();
GRANT SELECT ON sys.dm_os_windows_info TO PUBLIC;

/*
 * Two clerks: the buffers in use, and all the rest.  The sum is Total Server Memory.
 */
CREATE OR REPLACE VIEW sys.dm_os_memory_clerks AS
SELECT
  CAST(sys.babelfish_address(c.n) AS sys.varbinary(8)) AS memory_clerk_address,
  CAST(c.type AS sys.nvarchar(60)) AS type,
  CAST(c.name AS sys.nvarchar(256)) AS name,
  CAST(0 AS SMALLINT) AS memory_node_id,
  CAST(c.kb AS BIGINT) AS pages_kb,
  CAST(0 AS BIGINT) AS virtual_memory_reserved_kb,
  CAST(0 AS BIGINT) AS virtual_memory_committed_kb,
  CAST(0 AS BIGINT) AS awe_allocated_kb,
  CAST(0 AS BIGINT) AS shared_memory_reserved_kb,
  CAST(0 AS BIGINT) AS shared_memory_committed_kb,
  CAST(8192 AS BIGINT) AS page_size_in_bytes,
  CAST(sys.babelfish_address(c.n) AS sys.varbinary(8)) AS page_allocator_address,
  CAST(sys.babelfish_address(0) AS sys.varbinary(8)) AS host_address,
  CAST(c.broker AS sys.nvarchar(60)) AS parent_memory_broker_type
FROM sys.babelfish_os_info(sys.babelfish_max_server_memory()) i
CROSS JOIN LATERAL (VALUES
  (16384, 'MEMORYCLERK_SQLBUFFERPOOL', 'Client-Default', i.buffers_kb, NULL),
  (16385, 'MEMORYCLERK_SQLGENERAL', 'Client-Default', i.committed_kb - i.buffers_kb, 'MEMORYBROKER_FOR_STEAL')
) AS c(n, type, name, kb, broker)
WHERE sys.babelfish_require_server_state();
GRANT SELECT ON sys.dm_os_memory_clerks TO PUBLIC;

/*
 * There is no cache that the sessions share, except the buffers.
 */
CREATE OR REPLACE VIEW sys.dm_os_memory_cache_counters AS
SELECT
  CAST(sys.babelfish_address(0) AS sys.varbinary(8)) AS cache_address,
  CAST('' AS sys.nvarchar(256)) AS name,
  CAST('' AS sys.nvarchar(60)) AS type,
  CAST(0 AS BIGINT) AS pages_kb,
  CAST(NULL AS BIGINT) AS pages_in_use_kb,
  CAST(0 AS BIGINT) AS entries_count,
  CAST(0 AS BIGINT) AS entries_in_use_count
/* no row, or the error */
WHERE NOT sys.babelfish_require_server_state();
GRANT SELECT ON sys.dm_os_memory_cache_counters TO PUBLIC;

/*
 * The pages of all databases in the shared buffers.  page_id is the number of the page
 * in its table or index, as each has a file of its own.
 */
CREATE OR REPLACE VIEW sys.dm_os_buffer_descriptors AS
SELECT
  CAST(b.database_id AS INT) AS database_id,
  CAST(1 AS INT) AS file_id,
  CAST(b.page_id AS INT) AS page_id,
  CAST(NULL AS INT) AS page_level,
  CAST(b.relid AS BIGINT) AS allocation_unit_id,
  CAST(CASE WHEN NOT b.is_main THEN 'PFS_PAGE' WHEN b.is_index THEN 'INDEX_PAGE' ELSE 'DATA_PAGE' END AS sys.nvarchar(60)) AS page_type,
  CAST(NULL AS INT) AS row_count,
  CAST(NULL AS INT) AS free_space_in_bytes,
  CAST(CASE WHEN b.is_modified THEN 1 ELSE 0 END AS sys.bit) AS is_modified,
  CAST(0 AS INT) AS numa_node,
  CAST(NULL AS BIGINT) AS read_microsec,
  CAST(0 AS sys.bit) AS is_in_bpool_extension,
  CAST(0 AS INT) AS error_code,
  CAST(NULL AS sys.varbinary(8)) AS op_history,
  CAST(NULL AS sys.varbinary(8)) AS buffer_address,
  CAST(NULL AS sys.varbinary(8)) AS latch_address,
  CAST(NULL AS sys.nvarchar(256)) AS latch_desc
FROM sys.babelfish_buffers() b;
GRANT SELECT ON sys.dm_os_buffer_descriptors TO PUBLIC;

/*
 * There is no SQL Server Agent, so there is no row that says it is stopped.
 */
CREATE OR REPLACE VIEW sys.dm_server_services AS
SELECT
  CAST('SQL Server (MSSQLSERVER)' AS sys.nvarchar(256)) AS servicename,
  CAST(2 AS INT) AS startup_type,
  CAST('Automatic' AS sys.nvarchar(256)) AS startup_type_desc,
  CAST(4 AS INT) AS status,
  CAST('Running' AS sys.nvarchar(256)) AS status_desc,
  CAST(i.pid AS INT) AS process_id,
  CAST(pg_catalog.to_char(pg_catalog.pg_postmaster_start_time(), 'YYYY-MM-DD HH24:MI:SS.US TZH:TZM') AS sys.datetimeoffset) AS last_startup_time,
  CAST('' AS sys.nvarchar(256)) AS service_account,
  CAST('' AS sys.nvarchar(256)) AS filename,
  CAST('N' AS sys.nvarchar(1)) AS is_clustered,
  CAST(NULL AS sys.nvarchar(256)) AS cluster_nodename,
  CAST('N' AS sys.nvarchar(1)) AS instant_file_initialization_enabled
FROM sys.babelfish_os_info(sys.babelfish_max_server_memory()) i
WHERE sys.babelfish_require_server_state();
GRANT SELECT ON sys.dm_server_services TO PUBLIC;

CREATE OR REPLACE VIEW sys.dm_server_registry AS
SELECT
  CAST(NULL AS sys.nvarchar(256)) AS registry_key,
  CAST(NULL AS sys.nvarchar(256)) AS value_name,
  CAST(NULL AS sys.sql_variant) AS value_data
/* no row, or the error */
WHERE NOT sys.babelfish_require_server_state();
GRANT SELECT ON sys.dm_server_registry TO PUBLIC;

CREATE OR REPLACE VIEW sys.dm_server_memory_dumps AS
SELECT
  CAST('' AS sys.nvarchar(256)) AS filename,
  CAST('1900-01-01' AS sys.datetimeoffset) AS creation_time,
  CAST(NULL AS BIGINT) AS size_in_bytes
/* no row, or the error */
WHERE NOT sys.babelfish_require_server_state();
GRANT SELECT ON sys.dm_server_memory_dumps TO PUBLIC;

CREATE OR REPLACE VIEW sys.dm_os_cluster_nodes AS
SELECT
  CAST(NULL AS sys.nvarchar(128)) AS "NodeName",
  CAST(NULL AS INT) AS status,
  CAST('' AS sys.varchar(7)) AS status_description,
  CAST(NULL AS sys.bit) AS is_current_owner
/* no row, or the error */
WHERE NOT sys.babelfish_require_server_state();
GRANT SELECT ON sys.dm_os_cluster_nodes TO PUBLIC;

/*
 * There is no resource governor: the two pools that always exist.  The server does not
 * tell its own work from that of the users, so all of it is in the default one.
 */
CREATE OR REPLACE VIEW sys.dm_resource_governor_resource_pools AS
SELECT
  CAST(p.id AS INT) AS pool_id,
  CAST(p.name AS sys.nvarchar(256)) AS name,
  CAST(pg_catalog.pg_postmaster_start_time() AS sys.datetime) AS statistics_start_time,
  CAST(CASE p.id WHEN 2 THEN i.user_ms + i.system_ms ELSE 0 END AS BIGINT) AS total_cpu_usage_ms,
  CAST(0 AS BIGINT) AS cache_memory_kb,
  CAST(0 AS BIGINT) AS compile_memory_kb,
  CAST(0 AS BIGINT) AS used_memgrant_kb,
  CAST(0 AS BIGINT) AS total_memgrant_count,
  CAST(0 AS BIGINT) AS total_memgrant_timeout_count,
  CAST(0 AS INT) AS active_memgrant_count,
  CAST(0 AS BIGINT) AS active_memgrant_kb,
  CAST(0 AS INT) AS memgrant_waiter_count,
  CAST(i.target_kb AS BIGINT) AS max_memory_kb,
  CAST(CASE p.id WHEN 2 THEN i.committed_kb ELSE 0 END AS BIGINT) AS used_memory_kb,
  CAST(i.target_kb AS BIGINT) AS target_memory_kb,
  CAST(0 AS BIGINT) AS out_of_memory_count,
  CAST(0 AS INT) AS min_cpu_percent,
  CAST(100 AS INT) AS max_cpu_percent,
  CAST(0 AS INT) AS min_memory_percent,
  CAST(100 AS INT) AS max_memory_percent,
  CAST(100 AS INT) AS cap_cpu_percent,
  CAST(NULL AS INT) AS min_iops_per_volume,
  CAST(NULL AS INT) AS max_iops_per_volume,
  CAST(NULL AS INT) AS read_io_queued_total,
  CAST(NULL AS INT) AS read_io_issued_total,
  CAST(CASE p.id WHEN 2 THEN LEAST(io.r, 2147483647) ELSE 0 END AS INT) AS read_io_completed_total,
  CAST(NULL AS INT) AS read_io_throttled_total,
  CAST(CASE p.id WHEN 2 THEN io.rb ELSE 0 END AS BIGINT) AS read_bytes_total,
  CAST(CASE p.id WHEN 2 THEN io.rms ELSE 0 END AS BIGINT) AS read_io_stall_total_ms,
  CAST(NULL AS BIGINT) AS read_io_stall_queued_ms,
  CAST(NULL AS INT) AS write_io_queued_total,
  CAST(NULL AS INT) AS write_io_issued_total,
  CAST(CASE p.id WHEN 2 THEN LEAST(io.w, 2147483647) ELSE 0 END AS INT) AS write_io_completed_total,
  CAST(NULL AS INT) AS write_io_throttled_total,
  CAST(CASE p.id WHEN 2 THEN io.wb ELSE 0 END AS BIGINT) AS write_bytes_total,
  CAST(CASE p.id WHEN 2 THEN io.wms ELSE 0 END AS BIGINT) AS write_io_stall_total_ms,
  CAST(NULL AS BIGINT) AS write_io_stall_queued_ms,
  CAST(NULL AS INT) AS io_issue_violations_total,
  CAST(NULL AS BIGINT) AS io_issue_delay_total_ms,
  CAST(NULL AS BIGINT) AS io_issue_ahead_total_ms,
  CAST(NULL AS INT) AS reserved_io_limited_by_volume_total,
  CAST(NULL AS BIGINT) AS io_issue_delay_non_throttled_total_ms,
  CAST(0 AS BIGINT) AS total_cpu_delayed_ms,
  CAST(CASE p.id WHEN 2 THEN i.user_ms + i.system_ms ELSE 0 END AS BIGINT) AS total_cpu_active_ms,
  CAST(0 AS BIGINT) AS total_cpu_violation_delay_ms,
  CAST(0 AS BIGINT) AS total_cpu_violation_sec,
  CAST(0 AS BIGINT) AS total_cpu_usage_preemptive_ms
FROM sys.babelfish_os_info(sys.babelfish_max_server_memory()) i
CROSS JOIN (SELECT CAST(SUM(f.reads) AS BIGINT) AS r, CAST(SUM(f.read_bytes) AS BIGINT) AS rb, CAST(SUM(f.read_ms) AS BIGINT) AS rms, CAST(SUM(f.writes) AS BIGINT) AS w, CAST(SUM(f.written_bytes) AS BIGINT) AS wb, CAST(SUM(f.write_ms) AS BIGINT) AS wms FROM sys.babelfish_file_io() f) AS io
CROSS JOIN (VALUES (1, 'internal'), (2, 'default')) AS p(id, name)
WHERE sys.babelfish_require_server_state();
GRANT SELECT ON sys.dm_resource_governor_resource_pools TO PUBLIC;

CREATE OR REPLACE VIEW sys.dm_resource_governor_workload_groups AS
SELECT
  CAST(p.id AS INT) AS group_id,
  CAST(p.name AS sys.nvarchar(256)) AS name,
  CAST(p.id AS INT) AS pool_id,
  CAST(2 AS INT) AS external_pool_id,
  CAST(pg_catalog.pg_postmaster_start_time() AS sys.datetime) AS statistics_start_time,
  CAST(CASE p.id WHEN 2 THEN c.batches ELSE 0 END AS BIGINT) AS total_request_count,
  CAST(0 AS BIGINT) AS total_queued_request_count,
  CAST(CASE p.id WHEN 2 THEN i.active ELSE 0 END AS INT) AS active_request_count,
  CAST(0 AS INT) AS queued_request_count,
  CAST(0 AS BIGINT) AS total_cpu_limit_violation_count,
  CAST(CASE p.id WHEN 2 THEN i.user_ms + i.system_ms ELSE 0 END AS BIGINT) AS total_cpu_usage_ms,
  CAST(0 AS BIGINT) AS max_request_cpu_time_ms,
  CAST(CASE p.id WHEN 2 THEN c.blocked ELSE 0 END AS INT) AS blocked_task_count,
  CAST(CASE p.id WHEN 2 THEN c.waits ELSE 0 END AS BIGINT) AS total_lock_wait_count,
  CAST(CASE p.id WHEN 2 THEN c.wait_ms ELSE 0 END AS BIGINT) AS total_lock_wait_time_ms,
  CAST(CASE p.id WHEN 2 THEN c.compilations ELSE 0 END AS BIGINT) AS total_query_optimization_count,
  CAST(0 AS BIGINT) AS total_suboptimal_plan_generation_count,
  CAST(0 AS BIGINT) AS total_reduced_memgrant_count,
  CAST(0 AS BIGINT) AS max_request_grant_memory_kb,
  CAST(0 AS BIGINT) AS active_parallel_thread_count,
  CAST('Medium' AS sys.nvarchar(256)) AS importance,
  CAST(25 AS INT) AS request_max_memory_grant_percent,
  CAST(0 AS INT) AS request_max_cpu_time_sec,
  CAST(0 AS INT) AS request_memory_grant_timeout_sec,
  CAST(0 AS INT) AS group_max_requests,
  CAST(0 AS INT) AS max_dop,
  CAST(1 AS INT) AS effective_max_dop,
  CAST(0 AS BIGINT) AS total_cpu_usage_preemptive_ms,
  CAST(25 AS FLOAT8) AS request_max_memory_grant_percent_numeric
FROM sys.babelfish_os_info(sys.babelfish_max_server_memory()) i
CROSS JOIN (
  SELECT MAX(CASE p.counter_name WHEN 'Batch Requests/sec' THEN p.cntr_value END) AS batches,
    MAX(CASE p.counter_name WHEN 'Processes blocked' THEN p.cntr_value END) AS blocked,
    MAX(CASE p.counter_name WHEN 'Lock Waits/sec' THEN p.cntr_value END) AS waits,
    MAX(CASE p.counter_name WHEN 'Lock Wait Time (ms)' THEN p.cntr_value END) AS wait_ms,
    MAX(CASE p.counter_name WHEN 'SQL Compilations/sec' THEN p.cntr_value END) AS compilations
  FROM sys.babelfish_performance_counters(0, false) p) AS c
CROSS JOIN (VALUES (1, 'internal'), (2, 'default')) AS p(id, name)
WHERE sys.babelfish_require_server_state();
GRANT SELECT ON sys.dm_resource_governor_workload_groups TO PUBLIC;

/*
 * The names, types and instances are those of SQL Server, with their trailing
 * blanks, as tools compare and compute with them.  A counter that PostgreSQL has no
 * number for is not here: a 0 would say that everything is fine.
 *
 * Each row of the databases is only computed if somebody asks for it.
 */
CREATE OR REPLACE VIEW sys.dm_os_performance_counters AS
SELECT
  CAST(c.object_name AS sys.nchar(128)) AS object_name,
  CAST(c.counter_name AS sys.nchar(128)) AS counter_name,
  CAST(c.instance_name AS sys.nchar(128)) AS instance_name,
  c.cntr_value,
  c.cntr_type
FROM sys.babelfish_performance_counters(sys.babelfish_max_server_memory(), true) c
UNION ALL
SELECT
  CAST('SQLServer:Databases' AS sys.nchar(128)),
  CAST(k.name AS sys.nchar(128)),
  CAST(COALESCE(d.name, '_Total') AS sys.nchar(128)),
  CAST(CASE k.id
    WHEN 1 THEN COALESCE(n.transactions, 0)
    WHEN 2 THEN COALESCE(n.write_transactions, 0)
    WHEN 3 THEN CASE WHEN d.database_id IS NULL
      THEN (SELECT CAST(SUM(sys.babelfish_file_pages(a.database_id, 1, 1)) AS BIGINT) FROM sys.databases a)
      ELSE sys.babelfish_file_pages(d.database_id, 1, 1) END * 8
    WHEN 4 THEN sys.babelfish_file_pages(1, 2, 1) * 8
    WHEN 5 THEN sys.babelfish_file_pages(1, 2, 2) * 8
    WHEN 6 THEN sys.babelfish_file_pages(1, 2, 2) * 100 / sys.babelfish_file_pages(1, 2, 1)
  END AS BIGINT),
  k.type
FROM (
  SELECT CAST(a.name AS TEXT) AS name, a.database_id FROM sys.databases a
  UNION ALL
  SELECT NULL, NULL
) d
LEFT JOIN (
  SELECT x.database_id, CAST(SUM(x.transactions) AS BIGINT) AS transactions, CAST(SUM(x.write_transactions) AS BIGINT) AS write_transactions
  FROM sys.babelfish_database_counters() x GROUP BY GROUPING SETS ((x.database_id), ())
) n ON n.database_id IS NOT DISTINCT FROM d.database_id
CROSS JOIN (VALUES
  (1, 'Transactions/sec', 272696576),
  (2, 'Write Transactions/sec', 272696576),
  (3, 'Data File(s) Size (KB)', 65792),
  (4, 'Log File(s) Size (KB)', 65792),
  (5, 'Log File(s) Used Size (KB)', 65792),
  (6, 'Percent Log Used', 65792)
) AS k(id, name, type);
GRANT SELECT ON sys.dm_os_performance_counters TO PUBLIC;

CREATE OR REPLACE VIEW sys.sysperfinfo AS
SELECT object_name, counter_name, instance_name, cntr_value, cntr_type FROM sys.dm_os_performance_counters;
GRANT SELECT ON sys.sysperfinfo TO PUBLIC;

/*
 * Only the waits that somebody counts.  SQL Server has 1400 rows, most of them 0; a
 * name that is missing here is not known, and not 0.
 *
 * Locks are looked for every 10 ms, so the time is right on average, and a shorter
 * wait is often not counted.  The longest wait is not known for WRITELOG and
 * PAGEIOLATCH_SH and is 0.
 */
CREATE OR REPLACE VIEW sys.dm_os_wait_stats AS
SELECT
  CAST(COALESCE(w.wait_type, sys.babelfish_wait_type(w.wait_event_type, w.wait_event)) AS sys.nvarchar(60)) AS wait_type,
  CAST(w.waits AS BIGINT) AS waiting_tasks_count,
  CAST(w.wait_ms AS BIGINT) AS wait_time_ms,
  CAST(w.max_wait_ms AS BIGINT) AS max_wait_time_ms,
  CAST(0 AS BIGINT) AS signal_wait_time_ms
FROM sys.babelfish_wait_counters() w;
GRANT SELECT ON sys.dm_os_wait_stats TO PUBLIC;

/*
 * PostgreSQL does not count how long its latches are waited for.
 */
CREATE OR REPLACE VIEW sys.dm_os_latch_stats AS
SELECT
  CAST('' AS sys.nvarchar(60)) AS latch_class,
  CAST(NULL AS BIGINT) AS waiting_requests_count,
  CAST(NULL AS BIGINT) AS wait_time_ms,
  CAST(NULL AS BIGINT) AS max_wait_time_ms
/* no row, or the error */
WHERE NOT sys.babelfish_require_server_state();
GRANT SELECT ON sys.dm_os_latch_stats TO PUBLIC;

/*
 * The tables and indexes of a database (NULL or 0: all), with the numbers that
 * sys.partitions has for them, and the statistics of PostgreSQL.  relid is the table
 * itself for a heap, and else the index.  A clustered index stands for its table.
 */
CREATE OR REPLACE FUNCTION sys.babelfish_index_relations(IN db INT, IN object INT, IN index INT)
RETURNS TABLE (database_id INT, object_id INT, index_id INT, partition_number INT, relid BIGINT, table_oid OID,
  index_scans BIGINT, table_scans BIGINT, last_index_scan TIMESTAMPTZ, last_table_scan TIMESTAMPTZ,
  inserted BIGINT, updated BIGINT, deleted BIGINT)
AS $$
SELECT CAST(n.dbid AS INT), CAST(COALESCE(part.parent, t.oid) AS INT), CAST(r.index_id AS INT), COALESCE(part.number, 1),
  CAST(r.relid AS BIGINT), t.oid,
  CASE WHEN r.index_id > 0 THEN pg_catalog.pg_stat_get_numscans(r.relid) ELSE 0 END,
  CASE WHEN r.index_id < 2 THEN pg_catalog.pg_stat_get_numscans(t.oid) ELSE 0 END,
  CASE WHEN r.index_id > 0 THEN pg_catalog.pg_stat_get_lastscan(r.relid) END,
  CASE WHEN r.index_id < 2 THEN pg_catalog.pg_stat_get_lastscan(t.oid) END,
  pg_catalog.pg_stat_get_tuples_inserted(t.oid), pg_catalog.pg_stat_get_tuples_updated(t.oid), pg_catalog.pg_stat_get_tuples_deleted(t.oid)
FROM sys.babelfish_namespace_ext n
INNER JOIN pg_catalog.pg_namespace s ON s.nspname = n.nspname
INNER JOIN pg_catalog.pg_class t ON t.relnamespace = s.oid AND t.relkind = 'r'
LEFT JOIN (
  SELECT i.inhrelid, i.inhparent AS parent, CAST(row_number() OVER (PARTITION BY i.inhparent ORDER BY c.relname) AS INT) AS number
  FROM pg_catalog.pg_inherits i INNER JOIN pg_catalog.pg_class c ON c.oid = i.inhrelid AND c.relkind = 'r'
) part ON part.inhrelid = t.oid
CROSS JOIN LATERAL (
  SELECT m.indexrelid AS relid, COALESCE(pm.index_id, m.index_id) AS index_id
  FROM sys.babelfish_index_map m
  LEFT JOIN pg_catalog.pg_inherits pi ON pi.inhrelid = m.indexrelid
  LEFT JOIN sys.babelfish_index_map pm ON pm.indexrelid = pi.inhparent
  WHERE m.indrelid = t.oid AND m.indislive
  UNION ALL
  SELECT t.oid, 0 WHERE NOT EXISTS (SELECT 1 FROM sys.babelfish_index_map m WHERE m.indrelid = t.oid AND m.index_id = 1)
) r
WHERE (COALESCE(db, 0) = 0 OR n.dbid = db)
AND (object IS NULL OR COALESCE(part.parent, t.oid) = CAST(CAST(object AS BIGINT) AS OID))
AND (COALESCE(index, -1) = -1 OR r.index_id = index)
/* not a table type */
AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_depend dep WHERE dep.classid = 'pg_catalog.pg_class'::pg_catalog.regclass AND dep.objid = t.oid AND dep.deptype = 'i')
$$ LANGUAGE SQL STABLE;
GRANT EXECUTE ON FUNCTION sys.babelfish_index_relations(INT, INT, INT) TO PUBLIC;

/* The errors of SQL Server for the parameters of sys.dm_db_index_physical_stats */
CREATE OR REPLACE FUNCTION sys.babelfish_check_physical_stats(IN db INT, IN object INT, IN index INT, IN mode TEXT) RETURNS BOOLEAN
AS $$
SELECT CASE
  WHEN NOT sys.babelfish_has_server_state() THEN sys.babelfish_server_state_error(297, '') = 0
  WHEN upper(COALESCE(mode, 'DEFAULT')) NOT IN ('', 'DEFAULT', 'LIMITED', 'SAMPLED', 'DETAILED') THEN sys.babelfish_server_state_error(2561, '5') = 0
  WHEN COALESCE(db, 0) <> 0 AND NOT EXISTS (SELECT 1 FROM sys.babelfish_sysdatabases d WHERE d.dbid = db)
    THEN sys.babelfish_server_state_error(2521, CAST(db AS TEXT)) = 0
  WHEN COALESCE(object, 0) <> 0 AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_class c WHERE c.oid = CAST(CAST(object AS BIGINT) AS OID))
    THEN sys.babelfish_server_state_error(2573, CAST(object AS TEXT)) = 0
  WHEN COALESCE(object, 0) <> 0 AND COALESCE(index, 0) > 0 AND NOT EXISTS (
      SELECT 1 FROM sys.babelfish_index_map m WHERE m.indrelid = CAST(CAST(object AS BIGINT) AS OID) AND m.index_id = index)
    THEN sys.babelfish_server_state_error(2591, CAST(index AS TEXT)) = 0
  ELSE true
END
$$ LANGUAGE SQL STABLE;
GRANT EXECUTE ON FUNCTION sys.babelfish_check_physical_stats(INT, INT, INT, TEXT) TO PUBLIC;

/*
 * From the statistics of PostgreSQL, which go on after a restart.  A scan of an index is
 * a seek, one of the whole table a scan of the heap or of the clustered index.
 * user_updates are rows, and not statements.
 */
CREATE OR REPLACE VIEW sys.dm_db_index_usage_stats AS
SELECT
  CAST(r.database_id AS SMALLINT) AS database_id,
  CAST(r.object_id AS INT) AS object_id,
  CAST(r.index_id AS INT) AS index_id,
  CAST(r.index_scans AS BIGINT) AS user_seeks,
  CAST(r.table_scans AS BIGINT) AS user_scans,
  CAST(0 AS BIGINT) AS user_lookups,
  CAST(r.inserted + r.updated + r.deleted AS BIGINT) AS user_updates,
  CAST(r.last_index_scan AS sys.datetime) AS last_user_seek,
  CAST(r.last_table_scan AS sys.datetime) AS last_user_scan,
  CAST(NULL AS sys.datetime) AS last_user_lookup,
  CAST(NULL AS sys.datetime) AS last_user_update,
  CAST(0 AS BIGINT) AS system_seeks,
  CAST(0 AS BIGINT) AS system_scans,
  CAST(0 AS BIGINT) AS system_lookups,
  CAST(0 AS BIGINT) AS system_updates,
  CAST(NULL AS sys.datetime) AS last_system_seek,
  CAST(NULL AS sys.datetime) AS last_system_scan,
  CAST(NULL AS sys.datetime) AS last_system_lookup,
  CAST(NULL AS sys.datetime) AS last_system_update
FROM (
  SELECT a.database_id, a.object_id, a.index_id, CAST(SUM(a.index_scans) AS BIGINT) AS index_scans, CAST(SUM(a.table_scans) AS BIGINT) AS table_scans,
    MAX(a.last_index_scan) AS last_index_scan, MAX(a.last_table_scan) AS last_table_scan,
    CAST(SUM(a.inserted) AS BIGINT) AS inserted, CAST(SUM(a.updated) AS BIGINT) AS updated, CAST(SUM(a.deleted) AS BIGINT) AS deleted
  FROM sys.babelfish_index_relations(NULL, NULL, NULL) a GROUP BY a.database_id, a.object_id, a.index_id
) r
WHERE sys.babelfish_require_server_state()
AND r.index_scans + r.table_scans + r.inserted + r.updated + r.deleted > 0;
GRANT SELECT ON sys.dm_db_index_usage_stats TO PUBLIC;

/*
 * Rows and scans.  PostgreSQL does not count locks and latches for each index.
 */
CREATE OR REPLACE FUNCTION sys.dm_db_index_operational_stats(IN p_database_id SMALLINT, IN p_table_id INT, IN p_index_id INT, IN p_partition_number INT)
RETURNS TABLE (
  database_id SMALLINT, object_id INT, index_id INT, partition_number INT, hobt_id BIGINT, leaf_insert_count BIGINT,
  leaf_delete_count BIGINT, leaf_update_count BIGINT, leaf_ghost_count BIGINT, nonleaf_insert_count BIGINT,
  nonleaf_delete_count BIGINT, nonleaf_update_count BIGINT, leaf_allocation_count BIGINT, nonleaf_allocation_count BIGINT,
  leaf_page_merge_count BIGINT, nonleaf_page_merge_count BIGINT, range_scan_count BIGINT, singleton_lookup_count BIGINT,
  forwarded_fetch_count BIGINT, lob_fetch_in_pages BIGINT, lob_fetch_in_bytes BIGINT, lob_orphan_create_count BIGINT,
  lob_orphan_insert_count BIGINT, row_overflow_fetch_in_pages BIGINT, row_overflow_fetch_in_bytes BIGINT,
  column_value_push_off_row_count BIGINT, column_value_pull_in_row_count BIGINT, row_lock_count BIGINT,
  row_lock_wait_count BIGINT, row_lock_wait_in_ms BIGINT, page_lock_count BIGINT, page_lock_wait_count BIGINT,
  page_lock_wait_in_ms BIGINT, index_lock_promotion_attempt_count BIGINT, index_lock_promotion_count BIGINT,
  page_latch_wait_count BIGINT, page_latch_wait_in_ms BIGINT, page_io_latch_wait_count BIGINT,
  page_io_latch_wait_in_ms BIGINT, tree_page_latch_wait_count BIGINT, tree_page_latch_wait_in_ms BIGINT,
  tree_page_io_latch_wait_count BIGINT, tree_page_io_latch_wait_in_ms BIGINT, page_compression_attempt_count BIGINT,
  page_compression_success_count BIGINT, version_generated_inrow BIGINT, version_generated_offrow BIGINT,
  ghost_version_inrow BIGINT, ghost_version_offrow BIGINT, insert_over_ghost_version_inrow BIGINT,
  insert_over_ghost_version_offrow BIGINT)
AS $$
SELECT
  CAST(r.database_id AS SMALLINT) AS database_id,
  CAST(r.object_id AS INT) AS object_id,
  CAST(r.index_id AS INT) AS index_id,
  CAST(r.partition_number AS INT) AS partition_number,
  CAST(r.relid AS BIGINT) AS hobt_id,
  CAST(r.inserted AS BIGINT) AS leaf_insert_count,
  CAST(r.deleted AS BIGINT) AS leaf_delete_count,
  CAST(r.updated AS BIGINT) AS leaf_update_count,
  CAST(0 AS BIGINT) AS leaf_ghost_count,
  CAST(0 AS BIGINT) AS nonleaf_insert_count,
  CAST(0 AS BIGINT) AS nonleaf_delete_count,
  CAST(0 AS BIGINT) AS nonleaf_update_count,
  CAST(0 AS BIGINT) AS leaf_allocation_count,
  CAST(0 AS BIGINT) AS nonleaf_allocation_count,
  CAST(0 AS BIGINT) AS leaf_page_merge_count,
  CAST(0 AS BIGINT) AS nonleaf_page_merge_count,
  CAST(r.index_scans + r.table_scans AS BIGINT) AS range_scan_count,
  CAST(0 AS BIGINT) AS singleton_lookup_count,
  CAST(0 AS BIGINT) AS forwarded_fetch_count,
  CAST(0 AS BIGINT) AS lob_fetch_in_pages,
  CAST(0 AS BIGINT) AS lob_fetch_in_bytes,
  CAST(0 AS BIGINT) AS lob_orphan_create_count,
  CAST(0 AS BIGINT) AS lob_orphan_insert_count,
  CAST(0 AS BIGINT) AS row_overflow_fetch_in_pages,
  CAST(0 AS BIGINT) AS row_overflow_fetch_in_bytes,
  CAST(0 AS BIGINT) AS column_value_push_off_row_count,
  CAST(0 AS BIGINT) AS column_value_pull_in_row_count,
  CAST(0 AS BIGINT) AS row_lock_count,
  CAST(0 AS BIGINT) AS row_lock_wait_count,
  CAST(0 AS BIGINT) AS row_lock_wait_in_ms,
  CAST(0 AS BIGINT) AS page_lock_count,
  CAST(0 AS BIGINT) AS page_lock_wait_count,
  CAST(0 AS BIGINT) AS page_lock_wait_in_ms,
  CAST(0 AS BIGINT) AS index_lock_promotion_attempt_count,
  CAST(0 AS BIGINT) AS index_lock_promotion_count,
  CAST(0 AS BIGINT) AS page_latch_wait_count,
  CAST(0 AS BIGINT) AS page_latch_wait_in_ms,
  CAST(0 AS BIGINT) AS page_io_latch_wait_count,
  CAST(0 AS BIGINT) AS page_io_latch_wait_in_ms,
  CAST(0 AS BIGINT) AS tree_page_latch_wait_count,
  CAST(0 AS BIGINT) AS tree_page_latch_wait_in_ms,
  CAST(0 AS BIGINT) AS tree_page_io_latch_wait_count,
  CAST(0 AS BIGINT) AS tree_page_io_latch_wait_in_ms,
  CAST(0 AS BIGINT) AS page_compression_attempt_count,
  CAST(0 AS BIGINT) AS page_compression_success_count,
  CAST(0 AS BIGINT) AS version_generated_inrow,
  CAST(0 AS BIGINT) AS version_generated_offrow,
  CAST(0 AS BIGINT) AS ghost_version_inrow,
  CAST(0 AS BIGINT) AS ghost_version_offrow,
  CAST(0 AS BIGINT) AS insert_over_ghost_version_inrow,
  CAST(0 AS BIGINT) AS insert_over_ghost_version_offrow
FROM sys.babelfish_index_relations(CAST(p_database_id AS INT), p_table_id, p_index_id) r
WHERE sys.babelfish_require_server_state()
AND (p_partition_number IS NULL OR p_partition_number = 0 OR p_partition_number = r.partition_number);
$$ LANGUAGE SQL VOLATILE;
GRANT EXECUTE ON FUNCTION sys.dm_db_index_operational_stats(SMALLINT, INT, INT, INT) TO PUBLIC;

/*
 * The pages come from the size of the file.  No index is read in any mode.
 *
 * avg_fragmentation_in_percent is NULL, which SQL Server has too for what it did not
 * look at, and no maintenance script does anything then.  A table of PostgreSQL is not
 * kept in the order of an index, so a number that means the same does not exist, and
 * a wrong one would make such a script rebuild all indexes every night.
 */
CREATE OR REPLACE FUNCTION sys.dm_db_index_physical_stats(IN p_database_id SMALLINT, IN p_object_id INT, IN p_index_id INT, IN p_partition_number INT, IN p_mode sys.nvarchar(20))
RETURNS TABLE (
  database_id SMALLINT, object_id INT, index_id INT, partition_number INT, index_type_desc sys.nvarchar(60),
  alloc_unit_type_desc sys.nvarchar(60), index_depth sys.tinyint, index_level sys.tinyint, avg_fragmentation_in_percent FLOAT8,
  fragment_count BIGINT, avg_fragment_size_in_pages FLOAT8, page_count BIGINT, avg_page_space_used_in_percent FLOAT8,
  record_count BIGINT, ghost_record_count BIGINT, version_ghost_record_count BIGINT, min_record_size_in_bytes INT,
  max_record_size_in_bytes INT, avg_record_size_in_bytes FLOAT8, forwarded_record_count BIGINT,
  compressed_page_count BIGINT, hobt_id BIGINT, columnstore_delete_buffer_state sys.tinyint, columnstore_delete_buffer_state_desc sys.nvarchar(60),
  version_record_count BIGINT, inrow_version_record_count BIGINT, inrow_diff_version_record_count BIGINT,
  total_inrow_version_payload_size_in_bytes BIGINT, offrow_regular_version_record_count BIGINT,
  offrow_long_term_version_record_count BIGINT)
AS $$
SELECT
  CAST(r.database_id AS SMALLINT) AS database_id,
  CAST(r.object_id AS INT) AS object_id,
  CAST(r.index_id AS INT) AS index_id,
  CAST(r.partition_number AS INT) AS partition_number,
  CAST(CASE r.index_id WHEN 0 THEN 'HEAP' WHEN 1 THEN 'CLUSTERED INDEX' ELSE 'NONCLUSTERED INDEX' END AS sys.nvarchar(60)) AS index_type_desc,
  CAST('IN_ROW_DATA' AS sys.nvarchar(60)) AS alloc_unit_type_desc,
  CAST(NULL AS sys.tinyint) AS index_depth,
  CAST(0 AS sys.tinyint) AS index_level,
  CAST(NULL AS FLOAT8) AS avg_fragmentation_in_percent,
  CAST(NULL AS BIGINT) AS fragment_count,
  CAST(NULL AS FLOAT8) AS avg_fragment_size_in_pages,
  CAST(sys.babelfish_partition_pages(r.relid, r.index_id, 1) AS BIGINT) AS page_count,
  CAST(NULL AS FLOAT8) AS avg_page_space_used_in_percent,
  CAST(CASE WHEN upper(p_mode) IN ('SAMPLED', 'DETAILED') THEN sys.babelfish_table_rows(r.table_oid) END AS BIGINT) AS record_count,
  CAST(NULL AS BIGINT) AS ghost_record_count,
  CAST(NULL AS BIGINT) AS version_ghost_record_count,
  CAST(NULL AS INT) AS min_record_size_in_bytes,
  CAST(NULL AS INT) AS max_record_size_in_bytes,
  CAST(NULL AS FLOAT8) AS avg_record_size_in_bytes,
  CAST(NULL AS BIGINT) AS forwarded_record_count,
  CAST(NULL AS BIGINT) AS compressed_page_count,
  CAST(r.relid AS BIGINT) AS hobt_id,
  CAST(0 AS sys.tinyint) AS columnstore_delete_buffer_state,
  CAST('NOT VALID' AS sys.nvarchar(60)) AS columnstore_delete_buffer_state_desc,
  CAST(NULL AS BIGINT) AS version_record_count,
  CAST(NULL AS BIGINT) AS inrow_version_record_count,
  CAST(NULL AS BIGINT) AS inrow_diff_version_record_count,
  CAST(NULL AS BIGINT) AS total_inrow_version_payload_size_in_bytes,
  CAST(NULL AS BIGINT) AS offrow_regular_version_record_count,
  CAST(NULL AS BIGINT) AS offrow_long_term_version_record_count
FROM sys.babelfish_index_relations(CAST(p_database_id AS INT), NULLIF(p_object_id, 0), p_index_id) r
WHERE sys.babelfish_check_physical_stats(CAST(p_database_id AS INT), p_object_id, p_index_id, CAST(p_mode AS TEXT))
AND (p_partition_number IS NULL OR p_partition_number = 0 OR p_partition_number = r.partition_number);
$$ LANGUAGE SQL VOLATILE;
GRANT EXECUTE ON FUNCTION sys.dm_db_index_physical_stats(SMALLINT, INT, INT, INT, sys.nvarchar(20)) TO PUBLIC;

/*
 * PostgreSQL does not look for missing indexes.
 */
CREATE OR REPLACE VIEW sys.dm_db_missing_index_details AS
SELECT
  CAST(0 AS INT) AS index_handle,
  CAST(0 AS SMALLINT) AS database_id,
  CAST(0 AS INT) AS object_id,
  CAST(NULL AS sys.nvarchar(4000)) AS equality_columns,
  CAST(NULL AS sys.nvarchar(4000)) AS inequality_columns,
  CAST(NULL AS sys.nvarchar(4000)) AS included_columns,
  CAST(NULL AS sys.nvarchar(4000)) AS statement
/* no row, or the error */
WHERE NOT sys.babelfish_require_server_state();
GRANT SELECT ON sys.dm_db_missing_index_details TO PUBLIC;

CREATE OR REPLACE VIEW sys.dm_db_missing_index_groups AS
SELECT
  CAST(0 AS INT) AS index_group_handle,
  CAST(0 AS INT) AS index_handle
/* no row, or the error */
WHERE NOT sys.babelfish_require_server_state();
GRANT SELECT ON sys.dm_db_missing_index_groups TO PUBLIC;

CREATE OR REPLACE VIEW sys.dm_db_missing_index_group_stats AS
SELECT
  CAST(0 AS INT) AS group_handle,
  CAST(NULL AS BIGINT) AS unique_compiles,
  CAST(NULL AS BIGINT) AS user_seeks,
  CAST(NULL AS BIGINT) AS user_scans,
  CAST(NULL AS sys.datetime) AS last_user_seek,
  CAST(NULL AS sys.datetime) AS last_user_scan,
  CAST(NULL AS FLOAT8) AS avg_total_user_cost,
  CAST(NULL AS FLOAT8) AS avg_user_impact,
  CAST(NULL AS BIGINT) AS system_seeks,
  CAST(NULL AS BIGINT) AS system_scans,
  CAST(NULL AS sys.datetime) AS last_system_seek,
  CAST(NULL AS sys.datetime) AS last_system_scan,
  CAST(NULL AS FLOAT8) AS avg_total_system_cost,
  CAST(NULL AS FLOAT8) AS avg_system_impact
/* no row, or the error */
WHERE NOT sys.babelfish_require_server_state();
GRANT SELECT ON sys.dm_db_missing_index_group_stats TO PUBLIC;

CREATE OR REPLACE FUNCTION sys.dm_db_missing_index_columns(IN p_handle INT)
RETURNS TABLE (
  column_id INT, column_name sys.nvarchar(4000), column_usage sys.nvarchar(4000))
AS $$
SELECT
  CAST(0 AS INT) AS column_id,
  CAST(NULL AS sys.nvarchar(4000)) AS column_name,
  CAST(NULL AS sys.nvarchar(4000)) AS column_usage
/* no row, or the error */
WHERE NOT sys.babelfish_require_server_state();
$$ LANGUAGE SQL VOLATILE;
GRANT EXECUTE ON FUNCTION sys.dm_db_missing_index_columns(INT) TO PUBLIC;

/* The sessions that the login may see: all, or only its own */
CREATE OR REPLACE FUNCTION sys.babelfish_visible_sessions(OUT session_id INT, OUT is_active BOOLEAN) RETURNS SETOF RECORD
AS $$
SELECT d.procid, a.state = 'active'
FROM sys.tsql_stat_get_activity('sessions') d
INNER JOIN pg_catalog.pg_stat_activity a ON a.pid = d.procid
WHERE d.procid = pg_catalog.pg_backend_pid() OR sys.babelfish_has_server_state()
$$ LANGUAGE SQL VOLATILE;
GRANT EXECUTE ON FUNCTION sys.babelfish_visible_sessions() TO PUBLIC;

/*
 * The pages that a session has in tempdb now.  What it has given back is not known, and
 * is missing in both numbers, so their difference is right.
 */
CREATE OR REPLACE VIEW sys.dm_db_session_space_usage AS
SELECT
  CAST(s.session_id AS INT) AS session_id,
  CAST(2 AS INT) AS database_id,
  CAST(COALESCE(p.user_pages, 0) AS BIGINT) AS user_objects_alloc_page_count,
  CAST(0 AS BIGINT) AS user_objects_dealloc_page_count,
  CAST(COALESCE(p.internal_pages, 0) AS BIGINT) AS internal_objects_alloc_page_count,
  CAST(0 AS BIGINT) AS internal_objects_dealloc_page_count,
  CAST(0 AS BIGINT) AS user_objects_deferred_dealloc_page_count
FROM sys.babelfish_visible_sessions() s
LEFT JOIN sys.babelfish_session_space() p ON p.session_id = s.session_id;
GRANT SELECT ON sys.dm_db_session_space_usage TO PUBLIC;

/*
 * Sorts and hashes belong to the statement that is running, temporary tables to the session.
 */
CREATE OR REPLACE VIEW sys.dm_db_task_space_usage AS
SELECT
  CAST(NULL AS sys.varbinary(8)) AS task_address,
  CAST(0 AS sys.bit) AS is_remote_task,
  CAST(s.session_id AS INT) AS session_id,
  CAST(0 AS INT) AS request_id,
  CAST(0 AS INT) AS exec_context_id,
  CAST(2 AS INT) AS database_id,
  CAST(0 AS BIGINT) AS user_objects_alloc_page_count,
  CAST(0 AS BIGINT) AS user_objects_dealloc_page_count,
  CAST(COALESCE(p.internal_pages, 0) AS BIGINT) AS internal_objects_alloc_page_count,
  CAST(0 AS BIGINT) AS internal_objects_dealloc_page_count
FROM sys.babelfish_visible_sessions() s
LEFT JOIN sys.babelfish_session_space() p ON p.session_id = s.session_id
WHERE s.is_active;
GRANT SELECT ON sys.dm_db_task_space_usage TO PUBLIC;

CALL sys.babelfish_drop_deprecated_object('view', 'sys', 'database_files_deprecated_in_6_1_0');
CALL sys.babelfish_drop_deprecated_object('view', 'sys', 'master_files_deprecated_in_6_1_0');
CALL sys.babelfish_drop_deprecated_object('view', 'sys', 'dm_os_sys_info_deprecated_in_6_1_0');

/* the two columns that babelfish_helpdb leaves empty */
CREATE OR REPLACE FUNCTION sys.babelfish_helpdb_size(IN database_id INT) RETURNS sys.nvarchar(13)
AS $$
SELECT CAST(pg_catalog.lpad(CAST(CAST(CAST(sys.babelfish_file_pages(database_id, 1, 1) AS FLOAT8) / CAST(128 AS FLOAT8) AS NUMERIC(15, 2)) AS TEXT) || ' MB', 13) AS sys.nvarchar(13));
$$ LANGUAGE SQL STABLE STRICT;
GRANT EXECUTE ON FUNCTION sys.babelfish_helpdb_size(INT) TO PUBLIC;

CREATE OR REPLACE FUNCTION sys.babelfish_helpdb_status(IN database_id INT) RETURNS sys.nvarchar(600)
AS $$
SELECT CAST('Status=' || d.state_desc || ', Updateability=' || CASE WHEN d.is_in_standby = 1 THEN 'READ_ONLY' ELSE 'READ_WRITE' END ||
  ', UserAccess=' || d.user_access_desc || ', Recovery=' || d.recovery_model_desc || ', Collation=' || d.collation_name ||
  CASE WHEN d.is_auto_create_stats_on = 1 THEN ', IsAutoCreateStatistics' ELSE '' END ||
  CASE WHEN d.is_auto_update_stats_on = 1 THEN ', IsAutoUpdateStatistics' ELSE '' END AS sys.nvarchar(600))
FROM sys.databases d WHERE d.database_id = $1;
$$ LANGUAGE SQL STABLE STRICT;
GRANT EXECUTE ON FUNCTION sys.babelfish_helpdb_status(INT) TO PUBLIC;

CREATE OR REPLACE PROCEDURE sys.sp_helpdb()
LANGUAGE 'pltsql'
AS $$
BEGIN
  SELECT
  CAST(name AS sys.nvarchar(128)),
  sys.babelfish_helpdb_size(dbid) AS db_size,
  CAST(owner AS sys.nvarchar(128)),
  CAST(dbid AS sys.int),
  CAST(created AS sys.nvarchar(11)),
  sys.babelfish_helpdb_status(dbid) AS status,
  CAST(compatibility_level AS sys.tinyint)
  FROM sys.babelfish_helpdb();

  RETURN 0;
END;
$$;

CREATE OR REPLACE PROCEDURE sys.sp_helpdb(IN "@dbname" VARCHAR(32))
LANGUAGE 'pltsql'
AS $$
BEGIN
  SELECT
  CAST(name AS sys.nvarchar(128)),
  sys.babelfish_helpdb_size(dbid) AS db_size,
  CAST(owner AS sys.nvarchar(128)),
  CAST(dbid AS sys.int),
  CAST(created AS sys.nvarchar(11)),
  sys.babelfish_helpdb_status(dbid) AS status,
  CAST(compatibility_level AS sys.tinyint)
  FROM sys.babelfish_helpdb(@dbname);

  SELECT
  CAST(f.name AS sys.nchar(128)) AS name,
  CAST(f.file_id AS smallint) AS fileid,
  CAST(f.physical_name AS sys.nchar(260)) AS filename,
  CAST(CASE WHEN f.file_id = 1 THEN 'PRIMARY' END AS sys.nvarchar(128)) AS filegroup,
  CAST(CAST(CAST(f.size AS bigint) * 8 AS sys.varchar(15)) + ' KB' AS sys.nvarchar(18)) AS size,
  CAST('Unlimited' AS sys.nvarchar(18)) AS maxsize,
  CAST('65536 KB' AS sys.nvarchar(18)) AS growth,
  CAST(CASE WHEN f.file_id = 1 THEN 'data only' ELSE 'log only' END AS sys.varchar(9)) AS usage
  FROM sys.babelfish_files f WHERE f.database_id = DB_ID(@dbname) ORDER BY f.file_id;

  RETURN 0;
END;
$$;

CREATE OR REPLACE PROCEDURE sys.sp_helpfile(IN "@filename" sys.sysname DEFAULT NULL)
LANGUAGE 'pltsql'
AS $$
BEGIN
  IF @filename IS NOT NULL AND sys.file_idex(@filename) IS NULL
  BEGIN
    DECLARE @error int;
    SET @error = sys.babelfish_server_state_error(15325, CAST(@filename AS text));
    RETURN 1;
  END

  /* with a name there is no column fileid */
  IF @filename IS NULL
    SELECT
      CAST(f.name AS sys.nvarchar(128)) AS name,
      CAST(f.file_id AS smallint) AS fileid,
      CAST(f.physical_name AS sys.nchar(260)) AS filename,
      CAST(CASE WHEN f.file_id = 1 THEN 'PRIMARY' END AS sys.nvarchar(128)) AS filegroup,
      CAST(CAST(CAST(f.size AS bigint) * 8 AS sys.varchar(15)) + ' KB' AS sys.nvarchar(18)) AS size,
      CAST('Unlimited' AS sys.nvarchar(18)) AS maxsize,
      CAST('65536 KB' AS sys.nvarchar(18)) AS growth,
      CAST(CASE WHEN f.file_id = 1 THEN 'data only' ELSE 'log only' END AS sys.varchar(9)) AS usage
    FROM sys.babelfish_files f WHERE f.database_id = DB_ID() ORDER BY f.file_id;
  ELSE
    SELECT
      CAST(f.name AS sys.nvarchar(128)) AS name,
      CAST(f.physical_name AS sys.nchar(260)) AS filename,
      CAST(CASE WHEN f.file_id = 1 THEN 'PRIMARY' END AS sys.nvarchar(128)) AS filegroup,
      CAST(CAST(CAST(f.size AS bigint) * 8 AS sys.varchar(15)) + ' KB' AS sys.nvarchar(18)) AS size,
      CAST('Unlimited' AS sys.nvarchar(18)) AS maxsize,
      CAST('65536 KB' AS sys.nvarchar(18)) AS growth,
      CAST(CASE WHEN f.file_id = 1 THEN 'data only' ELSE 'log only' END AS sys.varchar(9)) AS usage
    FROM sys.babelfish_files f WHERE f.database_id = DB_ID() AND f.file_id = sys.file_idex(@filename);
  RETURN 0;
END;
$$;
GRANT EXECUTE ON PROCEDURE sys.sp_helpfile(sys.sysname) TO PUBLIC;

/* DBCC SQLPERF(LOGSPACE), see tsqlIface.cpp */
CREATE OR REPLACE PROCEDURE sys.sp_babelfish_logspace()
LANGUAGE 'pltsql'
AS $$
BEGIN
  IF sys.babelfish_has_server_state() = CAST(0 AS sys.bit)
  BEGIN
    DECLARE @error int;
    SET @error = sys.babelfish_server_state_error(297, '');
    RETURN 1;
  END
  SELECT
    CAST(d.name AS sys.nvarchar(128)) AS "Database Name",
    CAST(sys.babelfish_file_pages(1, 2, 1) / 128.0 AS real) AS "Log Size (MB)",
    CAST(100.0 * sys.babelfish_file_pages(1, 2, 2) / sys.babelfish_file_pages(1, 2, 1) AS real) AS "Log Space Used (%)",
    CAST(0 AS int) AS "Status"
  FROM sys.databases d ORDER BY d.database_id;
  RETURN 0;
END;
$$;
GRANT EXECUTE ON PROCEDURE sys.sp_babelfish_logspace() TO PUBLIC;

CREATE OR REPLACE PROCEDURE sys.sp_babelfish_logspace_with_message()
LANGUAGE 'pltsql'
AS $$
BEGIN
  EXEC sys.sp_babelfish_logspace;
  PRINT 'DBCC execution completed. If DBCC printed error messages, contact your system administrator.';
  RETURN 0;
END;
$$;
GRANT EXECUTE ON PROCEDURE sys.sp_babelfish_logspace_with_message() TO PUBLIC;

CREATE OR REPLACE PROCEDURE sys.sp_server_info("@attribute_id" INT = NULL)
LANGUAGE 'pltsql'
AS $$
BEGIN
  SELECT CAST(v.attribute_id AS int) AS "attribute_id", CAST(v.attribute_name AS sys.varchar(60)) AS "attribute_name", CAST(v.attribute_value AS sys.varchar(255)) AS "attribute_value"
  FROM (VALUES
    (1, 'DBMS_NAME', 'Microsoft SQL Server'),
    (2, 'DBMS_VER', CONCAT('Microsoft SQL Server ', CASE CAST(SERVERPROPERTY('ProductMajorVersion') AS sys.varchar(10))
      WHEN '17' THEN '2025' WHEN '16' THEN '2022' WHEN '15' THEN '2019' WHEN '14' THEN '2017' WHEN '13' THEN '2016' WHEN '12' THEN '2014' ELSE '' END,
      ' - ', CAST(SERVERPROPERTY('ProductVersion') AS sys.varchar(60)))),
    (10, 'OWNER_TERM', 'owner'),
    (11, 'TABLE_TERM', 'table'),
    (12, 'MAX_OWNER_NAME_LENGTH', '128'),
    (13, 'TABLE_LENGTH', '128'),
    (14, 'MAX_QUAL_LENGTH', '128'),
    (15, 'COLUMN_LENGTH', '128'),
    (16, 'IDENTIFIER_CASE', 'MIXED'),
    (17, 'TX_ISOLATION', '2'),
    (18, 'COLLATION_SEQ', 'charset=iso_1 sort_order=nocase_iso charset_num=1 sort_order_num=52'),
    (19, 'SAVEPOINT_SUPPORT', 'Y'),
    (20, 'MULTI_RESULT_SETS', 'Y'),
    (22, 'ACCESSIBLE_TABLES', 'Y'),
    (100, 'USERID_LENGTH', '128'),
    (101, 'QUALIFIER_TERM', 'database'),
    (102, 'NAMED_TRANSACTIONS', 'Y'),
    (103, 'SPROC_AS_LANGUAGE', 'Y'),
    (104, 'ACCESSIBLE_SPROC', 'Y'),
    (105, 'MAX_INDEX_COLS', '16'),
    (106, 'RENAME_TABLE', 'Y'),
    (107, 'RENAME_COLUMN', 'Y'),
    (108, 'DROP_COLUMN', 'Y'),
    (109, 'INCREASE_COLUMN_LENGTH', 'Y'),
    (110, 'DDL_IN_TRANSACTION', 'Y'),
    (111, 'DESCENDING_INDEXES', 'Y'),
    (112, 'SP_RENAME', 'Y'),
    (113, 'REMOTE_SPROC', 'Y'),
    (500, 'SYS_SPROC_VERSION', CAST(SERVERPROPERTY('ProductVersion') AS sys.varchar(60)))
  ) AS v(attribute_id, attribute_name, attribute_value)
  WHERE @attribute_id IS NULL OR v.attribute_id = @attribute_id
  ORDER BY v.attribute_id;
  RETURN 0;
END;
$$;
GRANT EXECUTE ON PROCEDURE sys.sp_server_info(INT) TO PUBLIC;

/* End of server state: functions, views and procedures */

-- begin: CONVERT between binary and text in hexadecimal notation
-- The bytes that a text in hexadecimal notation means, with 0x before it (style 1)
-- or without (style 2). Blanks at the end do not count, as in SQL Server.
CREATE OR REPLACE FUNCTION sys.babelfish_hex_to_bytes(IN input_value TEXT, IN style INTEGER, IN target TEXT)
RETURNS bytea
AS
$BODY$
DECLARE
    hex TEXT COLLATE "C" := PG_CATALOG.rtrim(input_value, ' ');
BEGIN
    IF style = 1 THEN
        IF PG_CATALOG.lower(PG_CATALOG.left(hex, 2)) <> '0x' COLLATE "C" THEN
            RAISE EXCEPTION 'Error converting data type varchar to %.', target;
        END IF;
        hex := PG_CATALOG.substr(hex, 3);
    END IF;
    IF PG_CATALOG.length(hex) % 2 <> 0 OR hex ~ '[^0-9A-Fa-f]' COLLATE "C" THEN
        RAISE EXCEPTION 'Error converting data type varchar to %.', target;
    END IF;
    RETURN PG_CATALOG.decode(hex, 'hex');
END;
$BODY$
LANGUAGE plpgsql
IMMUTABLE
STRICT;

CREATE OR REPLACE FUNCTION sys.babelfish_conv_string_to_binary(IN input_value ANYELEMENT, IN style NUMERIC DEFAULT 0)
RETURNS sys.binary
AS
$BODY$
DECLARE
    result bytea;
BEGIN
    IF style = 0 THEN
        CASE pg_typeof(input_value)
			WHEN 'sys.nvarchar'::regtype THEN
				RETURN sys.nvarcharbinary(input_value, -1, true);
			WHEN 'sys.nchar'::regtype THEN
				RETURN sys.ncharbinary(input_value, -1, true);
			ELSE
                RETURN CAST(input_value AS sys.binary);
        END CASE;
    ELSIF style IN (1, 2) THEN
        result := sys.babelfish_hex_to_bytes(input_value::TEXT, style::INTEGER, 'binary');
    ELSE
        RAISE EXCEPTION 'The style % is not supported for conversions from varchar to binary.', style;
    END IF;

    RETURN CAST(result AS sys.binary);
END;
$BODY$
LANGUAGE plpgsql
IMMUTABLE
STRICT;

CREATE OR REPLACE FUNCTION sys.babelfish_conv_string_to_varbinary(IN input_value anyelement, IN style NUMERIC DEFAULT 0) 
RETURNS sys.varbinary 
AS 
$BODY$
DECLARE
    result bytea; 
BEGIN
    IF style = 0 THEN
        CASE pg_typeof(input_value)
			WHEN 'sys.nvarchar'::regtype THEN
				RETURN sys.nvarcharvarbinary(input_value, -1, true);
			WHEN 'sys.nchar'::regtype THEN
				RETURN sys.ncharvarbinary(input_value, -1, true);
			ELSE
                RETURN CAST(input_value AS sys.varbinary);
        END CASE;
    ELSIF style IN (1, 2) THEN
        result := sys.babelfish_hex_to_bytes(input_value::TEXT, style::INTEGER, 'varbinary');
    ELSE
        RAISE EXCEPTION 'The style % is not supported for conversions from varchar to varbinary.', style;
    END IF;

    RETURN CAST(result AS sys.varbinary);
END;
$BODY$ 
LANGUAGE plpgsql
IMMUTABLE
STRICT;

CREATE OR REPLACE FUNCTION sys.babelfish_conv_to_varchar(IN typename TEXT,
														IN arg anyelement,
														IN p_style NUMERIC DEFAULT -1,
                                                        IN p_style_specified BOOLEAN DEFAULT FALSE)
RETURNS sys.VARCHAR
AS
$BODY$
DECLARE
	v_style SMALLINT;
	v_hex TEXT COLLATE "C";
	v_binary BOOL;
	v_length INTEGER;
BEGIN
	v_style := floor(p_style)::SMALLINT;

	-- hexadecimal notation, with 0x (1) or without (2); only whole bytes of what fits
	IF p_style_specified AND v_style IN (1, 2) THEN
		v_binary := pg_typeof(arg) IN ('bytea'::regtype, 'sys.varbinary'::regtype, 'sys.bbf_varbinary'::regtype,
			'sys.binary'::regtype, 'sys.bbf_binary'::regtype);
		-- a statement of its own, as not every type can be cast to sql_variant
		IF pg_typeof(arg) = 'sys.sql_variant'::regtype THEN
			v_binary := sys.sql_variant_property(arg::sys.sql_variant, 'BaseType')::TEXT IN ('varbinary', 'binary');
		END IF;
		IF v_binary THEN
			v_hex := PG_CATALOG.upper(PG_CATALOG.encode(arg::sys.bbf_varbinary::bytea, 'hex'));
			IF v_style = 1 THEN
				v_hex := '0x' || v_hex;
			END IF;
			v_length := PG_CATALOG.substring(typename, '[(]([0-9]+)[)]')::INTEGER;
			IF v_length IS NOT NULL THEN
				v_hex := PG_CATALOG.left(v_hex, v_length - v_length % 2);
			END IF;
			RETURN CAST(v_hex AS sys.VARCHAR);
		END IF;
	END IF;

    CASE pg_typeof(arg)
	WHEN 'date'::regtype THEN
		IF NOT p_style_specified AND v_style = -1 THEN
			RETURN sys.babelfish_conv_date_to_string(typename, arg);
		ELSE
			RETURN sys.babelfish_conv_date_to_string(typename, arg, p_style);
		END IF;
	WHEN 'time'::regtype THEN
		IF NOT p_style_specified AND v_style = -1 THEN
			RETURN sys.babelfish_conv_time_to_string(typename, 'TIME', arg);
		ELSE
			RETURN sys.babelfish_conv_time_to_string(typename, 'TIME', arg, p_style);
		END IF;
	WHEN 'sys.datetime'::regtype THEN
		IF NOT p_style_specified AND v_style = -1 THEN
			RETURN sys.babelfish_conv_datetime_to_string(typename, 'DATETIME', arg::timestamp);
		ELSE
			RETURN sys.babelfish_conv_datetime_to_string(typename, 'DATETIME', arg::timestamp, p_style);
		END IF;
	WHEN 'float'::regtype THEN
		IF NOT p_style_specified AND v_style = -1 THEN
			RETURN sys.babelfish_conv_float_to_string(typename, arg);
		ELSE
			RETURN sys.babelfish_conv_float_to_string(typename, arg, p_style);
		END IF;
	WHEN 'sys.money'::regtype THEN
        IF NOT p_style_specified AND v_style = -1 THEN
            RETURN sys.babelfish_conv_money_to_string(typename, arg::numeric(19,4));
        ELSE
            RETURN sys.babelfish_conv_money_to_string(typename, arg::numeric(19,4), p_style);
        END IF;
	WHEN 'bytea'::regtype, 'sys.varbinary'::regtype THEN
		IF lower(typename) LIKE 'nvarchar%' THEN
			RETURN (sys.varbinarysysnvarchar(arg, -1, true));
		ELSE
			RETURN CAST(arg AS sys.VARCHAR);
		END IF;
	WHEN 'sys.binary'::regtype THEN
		IF lower(typename) LIKE 'nvarchar%' THEN
			RETURN (sys.binarysysnvarchar(arg, -1, true));
		ELSE
			RETURN CAST(arg AS sys.VARCHAR);
		END IF;
    WHEN 'sys.smallmoney'::regtype THEN 
        IF NOT p_style_specified AND v_style = -1 THEN
            RETURN sys.babelfish_conv_money_to_string(typename, arg::numeric(10,4));
        ELSE
            RETURN sys.babelfish_conv_money_to_string(typename, arg::numeric(10,4), p_style);
        END IF;
	ELSE
		RETURN CAST(arg AS sys.VARCHAR);
	END CASE;
END;
$BODY$
LANGUAGE plpgsql
STABLE;
-- end: CONVERT between binary and text

-- Drops the temporary procedure used by the upgrade script.
-- Please have this be one of the last statements executed in this upgrade script.
DROP PROCEDURE sys.babelfish_drop_deprecated_object(varchar, varchar, varchar, varchar);

-- After upgrade, always run analyze for all babelfish catalogs.
CALL sys.analyze_babelfish_catalogs();

-- Reset search_path to not affect any subsequent scripts
SELECT set_config('search_path', trim(leading 'sys, ' from current_setting('search_path')), false);

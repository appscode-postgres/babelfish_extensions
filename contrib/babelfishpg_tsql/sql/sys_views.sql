/* Tsql system catalog views */

/*
 * Note: this view, although written efficiently might cause perfomance degradation when
 * joined with other system objects. One should try to use them as part of a materialized CTE.
 */
create or replace view sys.table_types_internal as
SELECT pt.typrelid
    FROM pg_catalog.pg_type pt
    INNER JOIN sys.schemas sch on pt.typnamespace = sch.schema_id
    INNER JOIN pg_catalog.pg_depend dep ON pt.typrelid = dep.objid
    INNER JOIN pg_catalog.pg_class pc ON pc.oid = dep.objid
    WHERE pt.typtype = 'c' AND dep.deptype = 'i'  AND pc.relkind = 'r';

create or replace view sys.tables as
with tt_internal as MATERIALIZED
(
  select * from sys.table_types_internal
)
select
  CAST(t.relname as sys._ci_sysname) as name
  , CAST(t.oid as int) as object_id
  , CAST(NULL as int) as principal_id
  , CAST(t.relnamespace  as int) as schema_id
  , 0 as parent_object_id
  , CAST('U' as sys.bpchar(2)) as type
  , CAST('USER_TABLE' as sys.nvarchar(60)) as type_desc
  , CAST((select PG_CATALOG.string_agg(
                  case
                  when option like 'bbf_rel_create_date=%%' then substring(option, 21)
                  else NULL
                  end, ',')
          from unnest(t.reloptions) as option)
        as sys.datetime) as create_date
  , CAST((select PG_CATALOG.string_agg(
                  case
                  when option like 'bbf_rel_create_date=%%' then substring(option, 21)
                  else NULL
                  end, ',')
          from unnest(t.reloptions) as option)
        as sys.datetime) as modify_date
  , CAST(0 as sys.bit) as is_ms_shipped
  , CAST(0 as sys.bit) as is_published
  , CAST(0 as sys.bit) as is_schema_published
  , case reltoastrelid when 0 then 0 else 1 end as lob_data_space_id
  , CAST(NULL as int) as filestream_data_space_id
  , CAST(relnatts as int) as max_column_id_used
  , CAST(0 as sys.bit) as lock_on_bulk_load
  , CAST(1 as sys.bit) as uses_ansi_nulls
  , CAST(0 as sys.bit) as is_replicated
  , CAST(0 as sys.bit) as has_replication_filter
  , CAST(0 as sys.bit) as is_merge_published
  , CAST(0 as sys.bit) as is_sync_tran_subscribed
  , CAST(0 as sys.bit) as has_unchecked_assembly_data
  , 0 as text_in_row_limit
  , CAST(0 as sys.bit) as large_value_types_out_of_row
  , CAST(0 as sys.bit) as is_tracked_by_cdc
  , CAST(0 as sys.tinyint) as lock_escalation
  , CAST('TABLE' as sys.nvarchar(60)) as lock_escalation_desc
  , CAST(0 as sys.bit) as is_filetable
  , CAST(0 as sys.tinyint) as durability
  , CAST('SCHEMA_AND_DATA' as sys.nvarchar(60)) as durability_desc
  , CAST(0 as sys.bit) is_memory_optimized
  , case relpersistence when 't' then CAST(2 as sys.tinyint) else CAST(0 as sys.tinyint) end as temporal_type
  , case relpersistence when 't' then CAST('SYSTEM_VERSIONED_TEMPORAL_TABLE' as sys.nvarchar(60)) else CAST('NON_TEMPORAL_TABLE' as sys.nvarchar(60)) end as temporal_type_desc
  , CAST(null as integer) as history_table_id
  , CAST(0 as sys.bit) as is_remote_data_archive_enabled
  , CAST(0 as sys.bit) as is_external
from pg_class t
inner join sys.schemas sch on sch.schema_id = t.relnamespace
left join tt_internal tt on t.oid = tt.typrelid
where tt.typrelid is null
and (t.relkind = 'r' or t.relkind = 'p')
and t.relispartition = false
and has_table_privilege(t.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER');
GRANT SELECT ON sys.tables TO PUBLIC;

create or replace view sys.shipped_objects_not_in_sys AS
-- This portion of view retrieves information on objects that reside in a schema in one specfic database.
-- For example, 'master_dbo' schema can only exist in the 'master' database.
-- Internally stored schema name (nspname) must be provided.
select t.name,t.type, ns.oid as schemaid from
(
  values
    ('xp_qv','master_dbo','P'),
    ('xp_instance_regread','master_dbo','P'),
    ('sp_addlinkedserver', 'master_dbo', 'P'),
    ('sp_addlinkedsrvlogin', 'master_dbo', 'P'),
    ('sp_dropserver', 'master_dbo', 'P'),
    ('sp_droplinkedsrvlogin', 'master_dbo', 'P'),
    ('sp_testlinkedserver', 'master_dbo', 'P'),
    ('sp_enum_oledb_providers','master_dbo','P'),
    ('fn_syspolicy_is_automation_enabled', 'msdb_dbo', 'FN'),
    ('syspolicy_configuration', 'msdb_dbo', 'V'),
    ('syspolicy_system_health_state', 'msdb_dbo', 'V')
) t(name,schema_name, type)
inner join pg_catalog.pg_namespace ns on t.schema_name = ns.nspname

union all

-- This portion of view retrieves information on objects that reside in a schema in any number of databases.
-- For example, 'dbo' schema can exist in the 'master', 'tempdb', 'msdb', and any user created database.
select t.name,t.type, ns.oid as schemaid from
(
  values
    ('sysdatabases','dbo','V')
) t (name, schema_name, type)
inner join sys.babelfish_namespace_ext b on t.schema_name = b.orig_name
inner join pg_catalog.pg_namespace ns on b.nspname = ns.nspname;
GRANT SELECT ON sys.shipped_objects_not_in_sys TO PUBLIC;

create or replace view sys.views as 
select 
  CAST(t.relname as sys.sysname) as name
  , t.oid::int as object_id
  , null::integer as principal_id
  , sch.schema_id::int as schema_id
  , 0 as parent_object_id
  , 'V'::sys.bpchar(2) as type
  , 'VIEW'::sys.nvarchar(60) as type_desc
  , vd.create_date::sys.datetime as create_date
  , vd.create_date::sys.datetime as modify_date
  , CAST(0 as sys.BIT) as is_ms_shipped 
  , CAST(0 as sys.BIT) as is_published 
  , CAST(0 as sys.BIT) as is_schema_published 
  , CAST(0 as sys.BIT) as with_check_option 
  , CAST(0 as sys.BIT) as is_date_correlation_view 
  , CAST(0 as sys.BIT) as is_tracked_by_cdc
from pg_class t inner join sys.schemas sch on (t.relnamespace = sch.schema_id)
left join sys.shipped_objects_not_in_sys nis on (nis.name = t.relname and nis.schemaid = sch.schema_id and nis.type = 'V')
left outer join sys.babelfish_view_def vd on t.relname::sys.sysname = vd.object_name and sch.name = vd.schema_name and vd.dbid = sys.db_id() 
where t.relkind = 'v'
and nis.name is null
and has_table_privilege(t.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER');
GRANT SELECT ON sys.views TO PUBLIC;

CREATE OR REPLACE FUNCTION sys.tsql_type_scale_helper(IN type TEXT, IN typemod INT, IN return_null_for_rest bool) RETURNS sys.TINYINT
AS $$
DECLARE
	scale INT;
	v_type TEXT COLLATE sys.database_default := type;
BEGIN
	IF v_type IS NULL THEN 
		RETURN -1;
	END IF;

	IF typemod = -1 THEN
		CASE v_type
		WHEN 'date' THEN scale = 0;
		WHEN 'datetime' THEN scale = 3;
		WHEN 'smalldatetime' THEN scale = 0;
		WHEN 'datetime2' THEN scale = 6;
		WHEN 'datetimeoffset' THEN scale = 6;
		WHEN 'decimal' THEN scale = 38;
		WHEN 'numeric' THEN scale = 38;
		WHEN 'money' THEN scale = 4;
		WHEN 'smallmoney' THEN scale = 4;
		WHEN 'time' THEN scale = 6;
		WHEN 'tinyint' THEN scale = 0;
		ELSE
			IF return_null_for_rest
				THEN scale = NULL;
			ELSE scale = 0;
			END IF;
		END CASE;
		RETURN scale;
	END IF;

	CASE v_type 
	WHEN 'decimal' THEN scale = (typemod - 4) & 65535;
	WHEN 'numeric' THEN scale = (typemod - 4) & 65535;
	WHEN 'money' THEN scale = 4;
	WHEN 'smallmoney' THEN scale = 4;
	WHEN 'smalldatetime' THEN scale = 0;
	WHEN 'datetime2' THEN
		CASE typemod 
		WHEN 0 THEN scale = 0;
		WHEN 1 THEN scale = 1;
		WHEN 2 THEN scale = 2;
		WHEN 3 THEN scale = 3;
		WHEN 4 THEN scale = 4;
		WHEN 5 THEN scale = 5;
		WHEN 6 THEN scale = 6;
		-- typemod = 7 is not possible for datetime2 in Babelfish but
		-- adding the case just in case we support it in future
		WHEN 7 THEN scale = 7;
		END CASE;
	WHEN 'datetimeoffset' THEN
		CASE typemod
		WHEN 0 THEN scale = 0;
		WHEN 1 THEN scale = 1;
		WHEN 2 THEN scale = 2;
		WHEN 3 THEN scale = 3;
		WHEN 4 THEN scale = 4;
		WHEN 5 THEN scale = 5;
		WHEN 6 THEN scale = 6;
		-- typemod = 7 is not possible for datetimeoffset in Babelfish
		-- but adding the case just in case we support it in future
		WHEN 7 THEN scale = 7;
		END CASE;
	WHEN 'time' THEN
		CASE typemod
		WHEN 0 THEN scale = 0;
		WHEN 1 THEN scale = 1;
		WHEN 2 THEN scale = 2;
		WHEN 3 THEN scale = 3;
		WHEN 4 THEN scale = 4;
		WHEN 5 THEN scale = 5;
		WHEN 6 THEN scale = 6;
		-- typemod = 7 is not possible for time in Babelfish but
		-- adding the case just in case we support it in future
		WHEN 7 THEN scale = 7;
		END CASE;
	ELSE
		IF return_null_for_rest
			THEN scale = NULL;
		ELSE scale = 0;
		END IF;
	END CASE;
	RETURN scale;
END;
$$ LANGUAGE plpgsql IMMUTABLE STRICT;

CREATE OR REPLACE FUNCTION sys.tsql_type_precision_helper(IN type TEXT, IN typemod INT) RETURNS sys.TINYINT
AS $$
DECLARE
	precision INT;
  v_type TEXT COLLATE sys.database_default := type;
BEGIN
	IF v_type IS NULL THEN 
		RETURN -1;
	END IF;

	IF typemod = -1 THEN
		CASE v_type
		WHEN 'bigint' THEN precision = 19;
		WHEN 'bit' THEN precision = 1;
		WHEN 'date' THEN precision = 10;
		WHEN 'datetime' THEN precision = 23;
		WHEN 'datetime2' THEN precision = 26;
		WHEN 'datetimeoffset' THEN precision = 33;
		WHEN 'decimal' THEN precision = 38;
		WHEN 'numeric' THEN precision = 38;
		WHEN 'float' THEN precision = 53;
		WHEN 'int' THEN precision = 10;
		WHEN 'money' THEN precision = 19;
		WHEN 'real' THEN precision = 24;
		WHEN 'smalldatetime' THEN precision = 16;
		WHEN 'smallint' THEN precision = 5;
		WHEN 'smallmoney' THEN precision = 10;
		WHEN 'time' THEN precision = 15;
		WHEN 'tinyint' THEN precision = 3;
		ELSE precision = 0;
		END CASE;
		RETURN precision;
	END IF;

	CASE v_type
	WHEN 'numeric' THEN precision = ((typemod - 4) >> 16) & 65535;
	WHEN 'decimal' THEN precision = ((typemod - 4) >> 16) & 65535;
	WHEN 'money' THEN precision = 19;
	WHEN 'smallmoney' THEN precision = 10;
	WHEN 'smalldatetime' THEN precision = 16;
	WHEN 'datetime2' THEN 
		CASE typemod 
		WHEN 0 THEN precision = 19;
		WHEN 1 THEN precision = 21;
		WHEN 2 THEN precision = 22;
		WHEN 3 THEN precision = 23;
		WHEN 4 THEN precision = 24;
		WHEN 5 THEN precision = 25;
		WHEN 6 THEN precision = 26;
		-- typemod = 7 is not possible for datetime2 in Babelfish but
		-- adding the case just in case we support it in future
		WHEN 7 THEN precision = 27;
		END CASE;
	WHEN 'datetimeoffset' THEN
		CASE typemod
		WHEN 0 THEN precision = 26;
		WHEN 1 THEN precision = 28;
		WHEN 2 THEN precision = 29;
		WHEN 3 THEN precision = 30;
		WHEN 4 THEN precision = 31;
		WHEN 5 THEN precision = 32;
		WHEN 6 THEN precision = 33;
		-- typemod = 7 is not possible for datetimeoffset in Babelfish
		-- but adding the case just in case we support it in future
		WHEN 7 THEN precision = 34;
		END CASE;
	WHEN 'time' THEN
		CASE typemod
		WHEN 0 THEN precision = 8;
		WHEN 1 THEN precision = 10;
		WHEN 2 THEN precision = 11;
		WHEN 3 THEN precision = 12;
		WHEN 4 THEN precision = 13;
		WHEN 5 THEN precision = 14;
		WHEN 6 THEN precision = 15;
		-- typemod = 7 is not possible for time in Babelfish but
		-- adding the case just in case we support it in future
		WHEN 7 THEN precision = 16;
		END CASE;
	ELSE precision = 0;
	END CASE;
	RETURN precision;
END;
$$ LANGUAGE plpgsql IMMUTABLE STRICT;


CREATE OR REPLACE FUNCTION sys.tsql_type_max_length_helper(IN type TEXT, IN typelen INT, IN typemod INT, IN for_sys_types boolean DEFAULT false, IN used_typmod_array boolean DEFAULT false)
RETURNS SMALLINT
AS $$
DECLARE
	max_length SMALLINT;
	precision INT;
	v_type TEXT COLLATE sys.database_default := type;
BEGIN
	-- unknown tsql type
	IF v_type IS NULL THEN
		RETURN CAST(typelen as SMALLINT);
	END IF;

	-- if using typmod_array from pg_proc.probin
	IF used_typmod_array THEN
		IF v_type = 'sysname' THEN
			RETURN 256;
		ELSIF (v_type in ('char', 'bpchar', 'varchar', 'binary', 'varbinary', 'nchar', 'nvarchar'))
		THEN
			IF typemod < 0 THEN -- max value. 
				RETURN -1;
			ELSIF v_type in ('nchar', 'nvarchar') THEN
				RETURN (2 * typemod);
			ELSE
				RETURN typemod;
			END IF;
		END IF;
	END IF;

	IF typelen != -1 THEN
		CASE v_type 
		WHEN 'tinyint' THEN max_length = 1;
		WHEN 'date' THEN max_length = 3;
		WHEN 'smalldatetime' THEN max_length = 4;
		WHEN 'smallmoney' THEN max_length = 4;
		WHEN 'datetime2' THEN
			IF typemod = -1 THEN max_length = 8;
			ELSIF typemod <= 2 THEN max_length = 6;
			ELSIF typemod <= 4 THEN max_length = 7;
			ELSEIF typemod <= 7 THEN max_length = 8;
			-- typemod = 7 is not possible for datetime2 in Babel
			END IF;
		WHEN 'datetimeoffset' THEN
			IF typemod = -1 THEN max_length = 10;
			ELSIF typemod <= 2 THEN max_length = 8;
			ELSIF typemod <= 4 THEN max_length = 9;
			ELSIF typemod <= 7 THEN max_length = 10;
			-- typemod = 7 is not possible for datetimeoffset in Babel
			END IF;
		WHEN 'time' THEN
			IF typemod = -1 THEN max_length = 5;
			ELSIF typemod <= 2 THEN max_length = 3;
			ELSIF typemod <= 4 THEN max_length = 4;
			ELSIF typemod <= 7 THEN max_length = 5;
			END IF;
		WHEN 'timestamp' THEN max_length = 8;
		WHEN 'vector' THEN max_length = -1; -- dummy as varchar max
		WHEN 'halfvec' THEN max_length = -1; -- dummy as varchar max
		WHEN 'sparsevec' THEN max_length = -1; -- dummy as varchar max
		ELSE max_length = typelen;
		END CASE;
		RETURN max_length;
	END IF;

	IF typemod = -1 THEN
		CASE 
		WHEN v_type in ('image', 'text', 'ntext') THEN max_length = 16;
		WHEN v_type = 'sql_variant' THEN max_length = 8016;
		WHEN v_type in ('varbinary', 'varchar', 'nvarchar') THEN 
			IF for_sys_types THEN max_length = 8000;
			ELSE max_length = -1;
			END IF;
		WHEN v_type in ('binary', 'char', 'bpchar', 'nchar') THEN max_length = 8000;
		WHEN v_type in ('decimal', 'numeric') THEN max_length = 17;
		WHEN v_type in ('geometry', 'geography') THEN max_length = -1;
		ELSE max_length = typemod;
		END CASE;
		RETURN max_length;
	END IF;

	CASE
	WHEN v_type in ('char', 'bpchar', 'varchar', 'binary', 'varbinary') THEN max_length = typemod - 4;
	WHEN v_type in ('nchar', 'nvarchar') THEN max_length = (typemod - 4) * 2;
	WHEN v_type = 'sysname' THEN max_length = (typemod - 4) * 2;
	WHEN v_type in ('numeric', 'decimal') THEN
		precision = ((typemod - 4) >> 16) & 65535;
		IF precision >= 1 and precision <= 9 THEN max_length = 5;
		ELSIF precision <= 19 THEN max_length = 9;
		ELSIF precision <= 28 THEN max_length = 13;
		ELSIF precision <= 38 THEN max_length = 17;
	ELSE max_length = typelen;
	END IF;
	ELSE
		max_length = typemod;
	END CASE;
	RETURN max_length;
END;
$$ LANGUAGE plpgsql IMMUTABLE STRICT;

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

CREATE OR replace view sys.foreign_key_columns as
SELECT DISTINCT
  CAST(c.oid AS INT) AS constraint_object_id
  ,CAST((generate_series(1,ARRAY_LENGTH(c.conkey,1))) AS INT) AS constraint_column_id
  ,CAST(c.conrelid AS INT) AS parent_object_id
  ,CAST((UNNEST (c.conkey)) AS INT) AS parent_column_id
  ,CAST(c.confrelid AS INT) AS referenced_object_id
  ,CAST((UNNEST(c.confkey)) AS INT) AS referenced_column_id
FROM pg_constraint c
WHERE c.contype = 'f'
AND (c.connamespace IN (SELECT schema_id FROM sys.schemas));
GRANT SELECT ON sys.foreign_key_columns TO PUBLIC;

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

CREATE OR replace view sys.identity_columns AS
SELECT 
  CAST(out_object_id AS INT) AS object_id
  , CAST(out_name AS SYSNAME) AS name
  , CAST(out_column_id AS INT) AS column_id
  , CAST(out_system_type_id AS TINYINT) AS system_type_id
  , CAST(out_user_type_id AS INT) AS user_type_id
  , CAST(out_max_length AS SMALLINT) AS max_length
  , CAST(out_precision AS TINYINT) AS precision
  , CAST(out_scale AS TINYINT) AS scale
  , CAST(out_collation_name AS SYSNAME) AS collation_name
  , CAST(out_is_nullable AS sys.BIT) AS is_nullable
  , CAST(out_is_ansi_padded AS sys.BIT) AS is_ansi_padded
  , CAST(out_is_rowguidcol AS sys.BIT) AS is_rowguidcol
  , CAST(out_is_identity AS sys.BIT) AS is_identity
  , CAST(out_is_computed AS sys.BIT) AS is_computed
  , CAST(out_is_filestream AS sys.BIT) AS is_filestream
  , CAST(out_is_replicated AS sys.BIT) AS is_replicated
  , CAST(out_is_non_sql_subscribed AS sys.BIT) AS is_non_sql_subscribed
  , CAST(out_is_merge_published AS sys.BIT) AS is_merge_published
  , CAST(out_is_dts_replicated AS sys.BIT) AS is_dts_replicated
  , CAST(out_is_xml_document AS sys.BIT) AS is_xml_document
  , CAST(out_xml_collection_id AS INT) AS xml_collection_id
  , CAST(out_default_object_id AS INT) AS default_object_id
  , CAST(out_rule_object_id AS INT) AS rule_object_id
  , CAST(out_is_sparse AS sys.BIT) AS is_sparse
  , CAST(out_is_column_set AS sys.BIT) AS is_column_set
  , CAST(out_generated_always_type AS TINYINT) AS generated_always_type
  , CAST(out_generated_always_type_desc AS NVARCHAR(60)) AS generated_always_type_desc
  , CAST(out_encryption_type AS INT) AS encryption_type
  , CAST(out_encryption_type_desc AS NVARCHAR(60)) AS encryption_type_desc
  , CAST(out_encryption_algorithm_name AS SYSNAME) AS encryption_algorithm_name
  , CAST(out_column_encryption_key_id AS INT) column_encryption_key_id
  , CAST(out_column_encryption_key_database_name AS SYSNAME) AS column_encryption_key_database_name
  , CAST(out_is_hidden AS sys.BIT) AS is_hidden
  , CAST(out_is_masked AS sys.BIT) AS is_masked
  , CAST(sys.ident_seed(OBJECT_NAME(sc.out_object_id)) AS SQL_VARIANT) AS seed_value
  , CAST(sys.ident_incr(OBJECT_NAME(sc.out_object_id)) AS SQL_VARIANT) AS increment_value
  , CAST(sys.babelfish_get_sequence_value(pg_get_serial_sequence(quote_ident(ext.nspname)||'.'||quote_ident(c.relname), a.attname)) AS SQL_VARIANT) AS last_value
  , CAST(0 as sys.BIT) as is_not_for_replication
FROM sys.columns_internal() sc
INNER JOIN pg_attribute a ON a.attrelid = sc.out_object_id AND sc.out_column_id = a.attnum
INNER JOIN pg_class c ON c.oid = a.attrelid
INNER JOIN sys.pg_namespace_ext ext ON ext.oid = c.relnamespace
WHERE NOT a.attisdropped
AND sc.out_is_identity::INTEGER = 1
AND pg_get_serial_sequence(quote_ident(ext.nspname)||'.'||quote_ident(c.relname), a.attname) IS NOT NULL
AND has_sequence_privilege(pg_get_serial_sequence(quote_ident(ext.nspname)||'.'||quote_ident(c.relname), a.attname), 'USAGE,SELECT,UPDATE');
GRANT SELECT ON sys.identity_columns TO PUBLIC;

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

CREATE OR replace view sys.key_constraints AS
SELECT
    CAST(c.conname AS SYSNAME) AS name
  , CAST(c.oid AS INT) AS object_id
  , CAST(0 AS INT) AS principal_id
  , CAST(sch.schema_id AS INT) AS schema_id
  , CAST(c.conrelid AS INT) AS parent_object_id
  , CAST(
    (CASE contype
      WHEN 'p' THEN CAST('PK' as sys.bpchar(2))
      WHEN 'u' THEN CAST('UQ' as sys.bpchar(2))
    END) 
    AS sys.bpchar(2)) AS type
  , CAST(
    (CASE contype
      WHEN 'p' THEN 'PRIMARY_KEY_CONSTRAINT'
      WHEN 'u' THEN 'UNIQUE_CONSTRAINT'
    END)
    AS NVARCHAR(60)) AS type_desc
  , CAST(NULL AS DATETIME) AS create_date
  , CAST(NULL AS DATETIME) AS modify_date
  , CAST(c.conindid AS INT) AS unique_index_id
  , CAST(0 AS sys.BIT) AS is_ms_shipped
  , CAST(0 AS sys.BIT) AS is_published
  , CAST(0 AS sys.BIT) AS is_schema_published
  , CAST(1 as sys.BIT) as is_system_named
FROM pg_constraint c
INNER JOIN sys.schemas sch ON sch.schema_id = c.connamespace
WHERE 
c.contype IN ('p', 'u');
GRANT SELECT ON sys.key_constraints TO PUBLIC;

create or replace view sys.procedures as
select
  cast(p.proname as sys.sysname) as name
  , cast(p.oid as int) as object_id
  , cast(null as int) as principal_id
  , cast(sch.schema_id as int) as schema_id
  , cast (0 as int) as parent_object_id
  , cast(case p.prokind
      when 'p' then 'P'
      when 'a' then 'AF'
      else
        case format_type(p.prorettype, null) when 'trigger'
          then 'TR'
          else 'FN'
        end
    end as sys.bpchar(2)) COLLATE sys.database_default as type
  , cast(case p.prokind
      when 'p' then 'SQL_STORED_PROCEDURE'
      when 'a' then 'AGGREGATE_FUNCTION'
      else
        case format_type(p.prorettype, null) when 'trigger'
          then 'SQL_TRIGGER'
          else 'SQL_SCALAR_FUNCTION'
        end
    end as sys.nvarchar(60)) as type_desc
  , cast(f.create_date as sys.datetime) as create_date
  , cast(f.create_date as sys.datetime) as modify_date
  , cast(0 as sys.bit) as is_ms_shipped
  , cast(0 as sys.bit) as is_published
  , cast(0 as sys.bit) as is_schema_published
  , cast(0 as sys.bit) as is_auto_executed
  , cast(0 as sys.bit) as is_execution_replicated
  , cast(0 as sys.bit) as is_repl_serializable_only
  , cast(0 as sys.bit) as skips_repl_constraints
from pg_proc p
inner join sys.schemas sch on sch.schema_id = p.pronamespace
left join sys.babelfish_function_ext f on p.proname = f.funcname and sch.schema_id::regnamespace::name = f.nspname
and sys.babelfish_get_pltsql_function_signature(p.oid) = f.funcsignature collate "C"
where 
format_type(p.prorettype, null) <> 'trigger'
and has_function_privilege(p.oid, 'EXECUTE');
GRANT SELECT ON sys.procedures TO PUBLIC;

create or replace view sys.sysforeignkeys as
select
  CAST(c.oid as int) as constid
  , CAST(c.conrelid as int) as fkeyid
  , CAST(c.confrelid as int) as rkeyid
  , a_con.attnum as fkey
  , a_conf.attnum as rkey
  , a_conf.attnum as keyno
from pg_constraint c
inner join pg_attribute a_con on a_con.attrelid = c.conrelid and a_con.attnum = any(c.conkey)
inner join pg_attribute a_conf on a_conf.attrelid = c.confrelid and a_conf.attnum = any(c.confkey)
where c.contype = 'f'
and (c.connamespace in (select schema_id from sys.schemas));
GRANT SELECT ON sys.sysforeignkeys TO PUBLIC;

-- begin: functions for running work, see src/exec_status.c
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

-- end: functions for running work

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

CREATE OR REPLACE FUNCTION sys.systypes_precision_helper(IN type TEXT, IN max_length SMALLINT)
RETURNS SMALLINT
AS $$
DECLARE
	precision SMALLINT;
	v_type TEXT COLLATE sys.database_default := type;
BEGIN
	CASE
	WHEN v_type in ('text', 'ntext', 'image') THEN precision = CAST(NULL AS SMALLINT);
	WHEN v_type in ('nchar', 'nvarchar', 'sysname') THEN precision = max_length/2;
	WHEN v_type = 'sql_variant' THEN precision = 0;
	ELSE
		precision = max_length;
	END CASE;
	RETURN precision;
END;
$$ LANGUAGE plpgsql IMMUTABLE STRICT;

CREATE OR REPLACE VIEW sys.systypes AS
SELECT name
  , CAST(system_type_id as int) as xtype
  , CAST((case when is_nullable = 1 then 0 else 1 end) as sys.tinyint) as status
  , CAST((case when user_type_id < 32767 then user_type_id::int else null end) as smallint) as xusertype
  , max_length as length
  , CAST(precision as sys.tinyint) as xprec
  , CAST(scale as sys.tinyint) as xscale
  , CAST(default_object_id as int) as tdefault
  , CAST(rule_object_id as int) as domain
  , CAST((case when schema_id < 32767 then schema_id::int else null end) as smallint) as uid
  , CAST(0 as smallint) as reserved
  , CAST(sys.CollationProperty(collation_name, 'CollationId') as int) as collationid
  , CAST((case when user_type_id < 32767 then user_type_id::int else null end) as smallint) as usertype
  , CAST((coalesce(sys.translate_pg_type_to_tsql(system_type_id), sys.translate_pg_type_to_tsql(user_type_id)) 
            in ('nvarchar', 'varchar', 'sysname', 'varbinary'))  
          as sys.bit) as variable
  , CAST(is_nullable as sys.bit) as allownulls
  , CAST(system_type_id as int) as type
  , CAST(null as sys.varchar(255)) as printfmt
  , (case when precision <> 0::sys.tinyint then precision::smallint
      else sys.systypes_precision_helper(sys.translate_pg_type_to_tsql(system_type_id), max_length) end) as prec
  , CAST(scale as sys.tinyint) as scale
  , collation_name as collation
FROM sys.types;
GRANT SELECT ON sys.systypes TO PUBLIC;

create or replace view sys.table_types as
select st.*
  , pt.typrelid::int as type_table_object_id
  , 0::sys.bit as is_memory_optimized -- return 0 until we support in-memory tables
from sys.types st
inner join pg_catalog.pg_type pt on st.user_type_id = pt.oid
where is_table_type = 1;
GRANT SELECT ON sys.table_types TO PUBLIC;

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

create or replace view sys.system_objects as
select
  name, object_id, principal_id, schema_id, 
  parent_object_id, type, type_desc, create_date, 
  modify_date, is_ms_shipped, is_published, is_schema_published
 from sys.all_objects o
inner join pg_namespace s on s.oid = o.schema_id
where s.nspname = 'sys';
GRANT SELECT ON sys.system_objects TO PUBLIC;

create or replace view sys.all_views as
SELECT
    CAST(c.relname AS sys.SYSNAME) as name
  , CAST(c.oid AS INT) as object_id
  , CAST(null AS INT) as principal_id
  , CAST(c.relnamespace as INT) as schema_id
  , CAST(0 as INT) as parent_object_id
  , CAST('V' as sys.bpchar(2)) as type
  , CAST('VIEW'as sys.nvarchar(60)) as type_desc
  , CAST(null as sys.datetime) as create_date
  , CAST(null as sys.datetime) as modify_date
  , CAST(((c.relnamespace::regnamespace::text = 'sys') or 
    c.relname in (select name from sys.shipped_objects_not_in_sys nis
  	where nis.name = c.relname and nis.schemaid = c.relnamespace and nis.type = 'V')) 
    as sys.bit) AS is_ms_shipped
  , CAST(0 as sys.bit) as is_published
  , CAST(0 as sys.bit) as is_schema_published
  , CAST(0 as sys.BIT) AS is_replicated
  , CAST(0 as sys.BIT) AS has_replication_filter
  , CAST(0 as sys.BIT) AS has_opaque_metadata
  , CAST(0 as sys.BIT) AS has_unchecked_assembly_data
  , CAST(
      CASE 
        WHEN (v.check_option = 'NONE') 
          THEN 0
        ELSE 1
      END
    AS sys.BIT) AS with_check_option
  , CAST(0 as sys.BIT) AS is_date_correlation_view
FROM pg_catalog.pg_namespace AS ns
INNER JOIN pg_class c ON ns.oid = c.relnamespace
INNER JOIN information_schema.views v ON c.relname = v.table_name AND ns.nspname = v.table_schema
WHERE c.relkind = 'v' AND ns.nspname in 
  (SELECT nspname from sys.babelfish_namespace_ext where dbid = sys.db_id() UNION ALL SELECT CAST('sys' AS NAME))
AND pg_is_other_temp_schema(ns.oid) = false
AND (pg_has_role(c.relowner, 'USAGE') = true
OR has_table_privilege(c.oid, 'SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER') = true
OR has_any_column_privilege(c.oid, 'SELECT, INSERT, UPDATE, REFERENCES') = true);
GRANT SELECT ON sys.all_views TO PUBLIC;

-- TODO: BABELFISH-506
CREATE OR REPLACE VIEW sys.triggers
AS
SELECT
  CAST(p.proname as sys.sysname) as name,
  CAST(tr.oid as int) as object_id,
  CAST(1 as sys.tinyint) as parent_class,
  CAST('OBJECT_OR_COLUMN' as sys.nvarchar(60)) AS parent_class_desc,
  CAST(tr.tgrelid as int) AS parent_id,
  CAST('TR' as sys.bpchar(2)) AS type,
  CAST('SQL_TRIGGER' as sys.nvarchar(60)) AS type_desc,
  CAST(f.create_date as sys.datetime) AS create_date,
  CAST(f.create_date as sys.datetime) AS modify_date,
  CAST(0 as sys.bit) AS is_ms_shipped,
  CAST(tr.tgenabled = 'D' AS sys.bit)	AS is_disabled,
  CAST(0 as sys.bit) AS is_not_for_replication,
  CAST(get_bit(CAST(CAST(tr.tgtype as int) as bit(7)),0) as sys.bit) AS is_instead_of_trigger
FROM pg_proc p
inner join sys.schemas sch on sch.schema_id = p.pronamespace
left join pg_trigger tr on tr.tgfoid = p.oid
left join sys.babelfish_function_ext f on p.proname = f.funcname and sch.schema_id::regnamespace::name = f.nspname
and sys.babelfish_get_pltsql_function_signature(p.oid) = f.funcsignature collate "C"
where 
has_function_privilege(p.oid, 'EXECUTE')
and p.prokind = 'f'
and format_type(p.prorettype, null) = 'trigger';
GRANT SELECT ON sys.triggers TO PUBLIC;

create or replace view sys.objects as
select
      CAST(t.name as sys.sysname) as name 
    , CAST(t.object_id as int) as object_id
    , CAST(t.principal_id as int) as principal_id
    , CAST(t.schema_id as int) as schema_id
    , CAST(t.parent_object_id as int) as parent_object_id
    , CAST('U' as char(2)) as type
    , CAST('USER_TABLE' as sys.nvarchar(60)) as type_desc
    , CAST(t.create_date as sys.datetime) as create_date
    , CAST(t.modify_date as sys.datetime) as modify_date
    , CAST(t.is_ms_shipped as sys.bit) as is_ms_shipped
    , CAST(t.is_published as sys.bit) as is_published
    , CAST(t.is_schema_published as sys.bit) as is_schema_published
from  sys.tables t
union all
select
      CAST(v.name as sys.sysname) as name
    , CAST(v.object_id as int) as object_id
    , CAST(v.principal_id as int) as principal_id
    , CAST(v.schema_id as int) as schema_id
    , CAST(v.parent_object_id as int) as parent_object_id
    , CAST('V' as char(2)) as type
    , CAST('VIEW' as sys.nvarchar(60)) as type_desc
    , CAST(v.create_date as sys.datetime) as create_date
    , CAST(v.modify_date as sys.datetime) as modify_date
    , CAST(v.is_ms_shipped as sys.bit) as is_ms_shipped
    , CAST(v.is_published as sys.bit) as is_published
    , CAST(v.is_schema_published as sys.bit) as is_schema_published
from  sys.views v
union all
select
      CAST(f.name as sys.sysname) as name
    , CAST(f.object_id as int) as object_id
    , CAST(f.principal_id as int) as principal_id
    , CAST(f.schema_id as int) as schema_id
    , CAST(f.parent_object_id as int) as parent_object_id
    , CAST('F' as char(2)) as type
    , CAST('FOREIGN_KEY_CONSTRAINT' as sys.nvarchar(60)) as type_desc
    , CAST(f.create_date as sys.datetime) as create_date
    , CAST(f.modify_date as sys.datetime) as modify_date
    , CAST(f.is_ms_shipped as sys.bit) as is_ms_shipped
    , CAST(f.is_published as sys.bit) as is_published
    , CAST(f.is_schema_published as sys.bit) as is_schema_published
 from sys.foreign_keys f
union all
select
      CAST(p.name as sys.sysname) as name
    , CAST(p.object_id as int) as object_id
    , CAST(p.principal_id as int) as principal_id
    , CAST(p.schema_id as int) as schema_id
    , CAST(p.parent_object_id as int) as parent_object_id
    , CAST(p.type as char(2)) as type
    , CAST(
        CASE p.type
        WHEN 'PK' THEN 'PRIMARY_KEY_CONSTRAINT'
        WHEN 'UQ' THEN 'UNIQUE_CONSTRAINT'
        END
      as sys.nvarchar(60)) as type_desc
    , CAST(p.create_date as sys.datetime) as create_date
    , CAST(p.modify_date as sys.datetime) as modify_date
    , CAST(p.is_ms_shipped as sys.bit) as is_ms_shipped
    , CAST(p.is_published as sys.bit) as is_published
    , CAST(p.is_schema_published as sys.bit) as is_schema_published
from sys.key_constraints p
union all
select
      CAST(pr.name as sys.sysname) as name
    , CAST(pr.object_id as int) as object_id
    , CAST(pr.principal_id as int) as principal_id
    , CAST(pr.schema_id as int) as schema_id
    , CAST(pr.parent_object_id as int) as parent_object_id
    , CAST(pr.type as char(2)) as type
    , CAST(pr.type_desc as sys.nvarchar(60)) as type_desc
    , CAST(pr.create_date as sys.datetime) as create_date
    , CAST(pr.modify_date as sys.datetime) as modify_date
    , CAST(pr.is_ms_shipped as sys.bit) as is_ms_shipped
    , CAST(pr.is_published as sys.bit) as is_published
    , CAST(pr.is_schema_published as sys.bit) as is_schema_published
 from sys.procedures pr
union all
select
      CAST(tr.name as sys.sysname) as name
    , CAST(tr.object_id as int) as object_id
    , CAST(NULL as int) as principal_id
    , CAST(p.relnamespace as int) as schema_id
    , CAST(tr.parent_id as int) as parent_object_id
    , CAST(tr.type as char(2)) as type
    , CAST(tr.type_desc as sys.nvarchar(60)) as type_desc
    , CAST(tr.create_date as sys.datetime) as create_date
    , CAST(tr.modify_date as sys.datetime) as modify_date
    , CAST(tr.is_ms_shipped as sys.bit) as is_ms_shipped
    , CAST(0 as sys.bit) as is_published
    , CAST(0 as sys.bit) as is_schema_published
  from sys.triggers tr
  inner join pg_class p on p.oid = tr.parent_id
union all 
select
    CAST(def.name as sys.sysname) as name
  , CAST(def.object_id as int) as object_id
  , CAST(def.principal_id as int) as principal_id
  , CAST(def.schema_id as int) as schema_id
  , CAST(def.parent_object_id as int) as parent_object_id
  , CAST(def.type as char(2)) as type
  , CAST(def.type_desc as sys.nvarchar(60)) as type_desc
  , CAST(def.create_date as sys.datetime) as create_date
  , CAST(def.modified_date as sys.datetime) as modify_date
  , CAST(def.is_ms_shipped as sys.bit) as is_ms_shipped
  , CAST(def.is_published as sys.bit) as is_published
  , CAST(def.is_schema_published as sys.bit) as is_schema_published
  from sys.default_constraints def
union all
select
    CAST(chk.name as sys.sysname) as name
  , CAST(chk.object_id as int) as object_id
  , CAST(chk.principal_id as int) as principal_id
  , CAST(chk.schema_id as int) as schema_id
  , CAST(chk.parent_object_id as int) as parent_object_id
  , CAST(chk.type as char(2)) as type
  , CAST(chk.type_desc as sys.nvarchar(60)) as type_desc
  , CAST(chk.create_date as sys.datetime) as create_date
  , CAST(chk.modify_date as sys.datetime) as modify_date
  , CAST(chk.is_ms_shipped as sys.bit) as is_ms_shipped
  , CAST(chk.is_published as sys.bit) as is_published
  , CAST(chk.is_schema_published as sys.bit) as is_schema_published
  from sys.check_constraints chk
union all
select
    CAST(p.relname as sys.sysname) as name
  , CAST(p.oid as int) as object_id
  , CAST(null as int) as principal_id
  , CAST(s.schema_id as int) as schema_id
  , CAST(0 as int) as parent_object_id
  , CAST('SO' as char(2)) as type
  , CAST('SEQUENCE_OBJECT' as sys.nvarchar(60)) as type_desc
  , CAST(null as sys.datetime) as create_date
  , CAST(null as sys.datetime) as modify_date
  , CAST(0 as sys.bit) as is_ms_shipped
  , CAST(0 as sys.bit) as is_published
  , CAST(0 as sys.bit) as is_schema_published
from pg_class p
inner join sys.schemas s on s.schema_id = p.relnamespace
and p.relkind = 'S'
union all
select
    CAST(('TT_' || tt.name collate "C" || '_' || tt.type_table_object_id) as sys.sysname) as name
  , CAST(tt.type_table_object_id as int) as object_id
  , CAST(tt.principal_id as int) as principal_id
  , CAST(tt.schema_id as int) as schema_id
  , CAST(0 as int) as parent_object_id
  , CAST('TT' as char(2)) as type
  , CAST('TABLE_TYPE' as sys.nvarchar(60)) as type_desc
  , CAST((select PG_CATALOG.string_agg(
                    case
                    when option like 'bbf_rel_create_date=%%' then substring(option, 21)
                    else NULL
                    end, ',')
          from unnest(c.reloptions) as option)
     as sys.datetime) as create_date
  , CAST((select PG_CATALOG.string_agg(
                    case
                    when option like 'bbf_rel_create_date=%%' then substring(option, 21)
                    else NULL
                    end, ',')
          from unnest(c.reloptions) as option)
     as sys.datetime) as modify_date
  , CAST(1 as sys.bit) as is_ms_shipped
  , CAST(0 as sys.bit) as is_published
  , CAST(0 as sys.bit) as is_schema_published
from sys.table_types tt
inner join pg_class c on tt.type_table_object_id = c.oid;
GRANT SELECT ON sys.objects TO PUBLIC;

create or replace view sys.sysobjects as
select
  CAST(s.name as sys._ci_sysname)
  , CAST(s.object_id as int) as id
  , CAST(s.type as sys.bpchar(2)) as xtype

  -- 'uid' is specified as type INT here, and not SMALLINT per SQL Server documentation.
  -- This is because if you routinely drop and recreate databases, it is possible for the
  -- dbo schema which relies on pg_catalog oid values to exceed the size of a smallint. 
  , CAST(s.schema_id as int) as uid
  , CAST(0 as smallint) as info
  , CAST(0 as int) as status
  , CAST(0 as int) as base_schema_ver
  , CAST(0 as int) as replinfo
  , CAST(s.parent_object_id as int) as parent_obj
  , CAST(s.create_date as sys.datetime) as crdate
  , CAST(0 as smallint) as ftcatid
  , CAST(0 as int) as schema_ver
  , CAST(0 as int) as stats_schema_ver
  , CAST(s.type as sys.bpchar(2)) as type
  , CAST(0 as smallint) as userstat
  , CAST(0 as smallint) as sysstat
  , CAST(0 as smallint) as indexdel
  , CAST(s.modify_date as sys.datetime) as refdate
  , CAST(0 as int) as version
  , CAST(0 as int) as deltrig
  , CAST(0 as int) as instrig
  , CAST(0 as int) as updtrig
  , CAST(0 as int) as seltrig
  , CAST(0 as int) as category
  , CAST(0 as smallint) as cache
from sys.objects s;
GRANT SELECT ON sys.sysobjects TO PUBLIC;

CREATE OR REPLACE VIEW sys.all_sql_modules_internal AS
SELECT
  ao.object_id AS object_id
  , CAST(
      CASE WHEN ao.type in ('P', 'FN', 'IN', 'TF', 'RF', 'IF') THEN COALESCE(f.definition, '')
      WHEN ao.type = 'V' THEN COALESCE(bvd.definition, '')
      ELSE NULL
      END
    AS sys.nvarchar) AS definition
  , CAST(1 as sys.bit)  AS uses_ansi_nulls
  , CAST(1 as sys.bit)  AS uses_quoted_identifier
  , CAST(0 as sys.bit)  AS is_schema_bound
  , CAST(0 as sys.bit)  AS uses_database_collation
  , CAST(0 as sys.bit)  AS is_recompiled
  , CAST(ao.type IN ('P', 'FN', 'IN', 'TF', 'RF', 'IF') 
        AND p.proisstrict 
    AS sys.bit) as null_on_null_input
  , null::integer as execute_as_principal_id
  , CAST(0 as sys.bit) as uses_native_compilation
  , CAST(ao.is_ms_shipped as INT) as is_ms_shipped
FROM sys.all_objects ao
LEFT OUTER JOIN sys.pg_namespace_ext nmext on ao.schema_id = nmext.oid
LEFT OUTER JOIN sys.babelfish_namespace_ext ext ON nmext.nspname = ext.nspname
LEFT OUTER JOIN sys.babelfish_view_def bvd 
 on (
      ext.orig_name = bvd.schema_name AND 
      ext.dbid = bvd.dbid AND
      ao.name = bvd.object_name 
   )
LEFT JOIN pg_proc p ON ao.object_id = CAST(p.oid AS INT)
LEFT JOIN sys.babelfish_function_ext f ON ao.name = f.funcname COLLATE "C" AND ao.schema_id::regnamespace::name = f.nspname
AND sys.babelfish_get_pltsql_function_signature(ao.object_id) = f.funcsignature COLLATE "C"
WHERE ao.type in ('P', 'RF', 'V', 'FN', 'IF', 'TF', 'R')
UNION ALL
SELECT
  ao.object_id AS object_id
  , CAST(COALESCE(f.definition, '') AS sys.nvarchar) AS definition
  , CAST(1 as sys.bit)  AS uses_ansi_nulls
  , CAST(1 as sys.bit)  AS uses_quoted_identifier
  , CAST(0 as sys.bit)  AS is_schema_bound
  , CAST(0 as sys.bit)  AS uses_database_collation
  , CAST(0 as sys.bit)  AS is_recompiled
  , CAST(0 AS sys.bit) as null_on_null_input
  , null::integer as execute_as_principal_id
  , CAST(0 as sys.bit) as uses_native_compilation
  , CAST(ao.is_ms_shipped as INT) as is_ms_shipped
FROM sys.all_objects ao
LEFT OUTER JOIN sys.pg_namespace_ext nmext on ao.schema_id = nmext.oid
LEFT JOIN pg_trigger tr ON ao.object_id = CAST(tr.oid AS INT)
LEFT JOIN sys.babelfish_function_ext f ON ao.name = f.funcname COLLATE "C" AND ao.schema_id::regnamespace::name = f.nspname
AND sys.babelfish_get_pltsql_function_signature(tr.tgfoid) = f.funcsignature COLLATE "C"
WHERE ao.type = 'TR';
GRANT SELECT ON sys.all_sql_modules_internal TO PUBLIC;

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

CREATE VIEW sys.syscharsets
AS
SELECT 1001 as type,
  1 as id,
  0 as csid,
  0 as status,
  NULL::nvarchar(128) as name,
  NULL::nvarchar(255) as description ,
  NULL::varbinary(6000) binarydefinition ,
  NULL::image definition;
GRANT SELECT ON sys.syscharsets TO PUBLIC;

CREATE OR REPLACE VIEW sys.computed_columns
AS
SELECT out_object_id as object_id
  , out_name as name
  , out_column_id as column_id
  , out_system_type_id as system_type_id
  , out_user_type_id as user_type_id
  , out_max_length as max_length
  , out_precision as precision
  , out_scale as scale
  , out_collation_name as collation_name
  , out_is_nullable as is_nullable
  , out_is_ansi_padded as is_ansi_padded
  , out_is_rowguidcol as is_rowguidcol
  , out_is_identity as is_identity
  , out_is_computed as is_computed
  , out_is_filestream as is_filestream
  , out_is_replicated as is_replicated
  , out_is_non_sql_subscribed as is_non_sql_subscribed
  , out_is_merge_published as is_merge_published
  , out_is_dts_replicated as is_dts_replicated
  , out_is_xml_document as is_xml_document
  , out_xml_collection_id as xml_collection_id
  , out_default_object_id as default_object_id
  , out_rule_object_id as rule_object_id
  , out_is_sparse as is_sparse
  , out_is_column_set as is_column_set
  , out_generated_always_type as generated_always_type
  , out_generated_always_type_desc as generated_always_type_desc
  , out_encryption_type as encryption_type
  , out_encryption_type_desc as encryption_type_desc
  , out_encryption_algorithm_name as encryption_algorithm_name
  , out_column_encryption_key_id as column_encryption_key_id
  , out_column_encryption_key_database_name as column_encryption_key_database_name
  , out_is_hidden as is_hidden
  , out_is_masked as is_masked
  , out_graph_type as graph_type
  , out_graph_type_desc as graph_type_desc
  , cast(tsql_get_expr(d.adbin, d.adrelid) AS sys.nvarchar) AS definition
  , 1::sys.bit AS uses_database_collation
  , 1::sys.bit AS is_persisted
FROM sys.columns_internal() sc
INNER JOIN pg_attribute a ON sc.out_object_id = a.attrelid AND sc.out_column_id = a.attnum
INNER JOIN pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum
WHERE a.attgenerated = 's' AND sc.out_is_computed::integer = 1;
GRANT SELECT ON sys.computed_columns TO PUBLIC;

CREATE OR REPLACE VIEW sys.endpoints 
AS
SELECT CAST('TSQL Default TCP' AS sys.sysname) AS name
	, CAST(4 AS int) AS endpoint_id
	, CAST(1 AS int) AS principal_id
	, CAST(2 AS sys.tinyint) AS protocol
	, CAST('TCP' AS sys.nvarchar(60)) AS protocol_desc
	, CAST(2 AS sys.tinyint) AS type
  , CAST('TSQL' AS sys.nvarchar(60)) AS type_desc
  , CAST(0 AS tinyint) AS state
  , CAST('STARTED' AS sys.nvarchar(60)) AS state_desc
  , CAST(0 AS sys.bit) AS is_admin_endpoint;
GRANT SELECT ON sys.endpoints TO PUBLIC;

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

-- internal function that returns relevant info needed
-- by sys.syscolumns view for all procedure parameters.
-- This separate function was needed to workaround BABEL-1597
CREATE OR REPLACE FUNCTION sys.proc_param_helper()
RETURNS TABLE (
    name sys.sysname,
    id int,
    xtype int,
    colid smallint,
    collationid int,
    prec smallint,
    scale int,
    isoutparam int,
    collation sys.sysname
)
AS
$$
BEGIN
RETURN QUERY
select params.parameter_name::sys.sysname
  , pgproc.oid::int
  , CAST(case when pgproc.proallargtypes is null then split_part(pgproc.proargtypes::varchar, ' ', params.ordinal_position)
    else split_part(btrim(pgproc.proallargtypes::text,'{}'), ',', params.ordinal_position) end AS int)
  , params.ordinal_position::smallint
  , coll.oid::int
  , params.numeric_precision::smallint
  , params.numeric_scale::int
  , case params.parameter_mode when 'OUT' then 1 when 'INOUT' then 1 else 0 end
  , params.collation_name::sys.sysname
from information_schema.routines routine
left join information_schema.parameters params
  on routine.specific_schema = params.specific_schema
  and routine.specific_name = params.specific_name
left join pg_collation coll on coll.collname = params.collation_name
/* assuming routine.specific_name is constructed by concatenating procedure name and oid */
left join pg_proc pgproc on routine.specific_name = nameconcatoid(pgproc.proname, pgproc.oid)
left join sys.schemas sch on sch.schema_id = pgproc.pronamespace;
END;
$$
LANGUAGE plpgsql STABLE;

CREATE OR REPLACE VIEW sys.syscolumns AS
SELECT out_name as name
  , out_object_id as id
  , out_system_type_id as xtype
  , 0::sys.tinyint as typestat
  , (case when out_user_type_id < 32767 then out_user_type_id else null end)::smallint as xusertype
  , out_max_length as length
  , 0::sys.tinyint as xprec
  , 0::sys.tinyint as xscale
  , out_column_id::smallint as colid
  , 0::smallint as xoffset
  , 0::sys.tinyint as bitpos
  , 0::sys.tinyint as reserved
  , 0::smallint as colstat
  , out_default_object_id::int as cdefault
  , out_rule_object_id::int as domain
  , 0::smallint as number
  , 0::smallint as colorder
  , null::sys.varbinary(8000) as autoval
  , out_offset as offset
  , out_collation_id as collationid
  , (case out_is_nullable::int when 1 then 8    else 0 end +
     case out_is_identity::int when 1 then 128  else 0 end)::sys.tinyint as status
  , out_system_type_id as type
  , (case when out_user_type_id < 32767 then out_user_type_id else null end)::smallint as usertype
  , null::sys.varchar(255) as printfmt
  , out_precision::smallint as prec
  , out_scale::int as scale
  , out_is_computed::int as iscomputed
  , 0::int as isoutparam
  , out_is_nullable::int as isnullable
  , out_collation_name::sys.sysname as collation
FROM sys.columns_internal()
union all
SELECT p.name
  , p.id
  , p.xtype
  , 0::sys.tinyint as typestat
  , (case when p.xtype < 32767 then p.xtype else null end)::smallint as xusertype
  , null as length
  , 0::sys.tinyint as xprec
  , 0::sys.tinyint as xscale
  , p.colid
  , 0::smallint as xoffset
  , 0::sys.tinyint as bitpos
  , 0::sys.tinyint as reserved
  , 0::smallint as colstat
  , null::int as cdefault
  , null::int as domain
  , 0::smallint as number
  , 0::smallint as colorder
  , null::sys.varbinary(8000) as autoval
  , 0::smallint as offset
  , collationid
  , (case p.isoutparam when 1 then 64 else 0 end)::sys.tinyint as status
  , p.xtype type
  , (case when p.xtype < 32767 then p.xtype else null end)::smallint as usertype
  , null::varchar(255) as printfmt
  , p.prec
  , p.scale
  , 0::int as iscomputed
  , p.isoutparam
  , 1::int as isnullable
  , p.collation
FROM sys.proc_param_helper() as p;
GRANT SELECT ON sys.syscolumns TO PUBLIC;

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

-- begin: running work, see src/exec_status.c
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

-- end: running work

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

CREATE OR REPLACE VIEW sys.syscurconfigs
AS
SELECT  c.value,
        c.configuration_id AS config,
        COALESCE(b.comment_syscurconfigs, c.description) AS comment,
        CASE
        	WHEN CAST(c.is_advanced as int) = 0 AND CAST(c.is_dynamic as int) = 0 THEN CAST(0 as smallint)
        	WHEN CAST(c.is_advanced as int) = 0 AND CAST(c.is_dynamic as int) = 1 THEN CAST(1 as smallint)
        	WHEN CAST(c.is_advanced as int) = 1 AND CAST(c.is_dynamic as int) = 0 THEN CAST(2 as smallint)
        	WHEN CAST(c.is_advanced as int) = 1 AND CAST(c.is_dynamic as int) = 1 THEN CAST(3 as smallint)
        END AS status
FROM sys.configurations c LEFT JOIN sys.babelfish_configurations b ON c.configuration_id = b.configuration_id;
GRANT SELECT ON sys.syscurconfigs TO PUBLIC;

CREATE OR REPLACE VIEW sys.sysconfigures
AS
SELECT  c.value_in_use AS value,
        c.configuration_id AS config,
        COALESCE(b.comment_sysconfigures, c.description) AS comment,
        CASE
        	WHEN CAST(c.is_advanced as int) = 0 AND CAST(c.is_dynamic as int) = 0 THEN CAST(0 as smallint)
        	WHEN CAST(c.is_advanced as int) = 0 AND CAST(c.is_dynamic as int) = 1 THEN CAST(1 as smallint)
        	WHEN CAST(c.is_advanced as int) = 1 AND CAST(c.is_dynamic as int) = 0 THEN CAST(2 as smallint)
        	WHEN CAST(c.is_advanced as int) = 1 AND CAST(c.is_dynamic as int) = 1 THEN CAST(3 as smallint)
        END AS status
FROM sys.configurations c LEFT JOIN sys.babelfish_configurations b ON c.configuration_id = b.configuration_id;
GRANT SELECT ON sys.sysconfigures TO PUBLIC;

CREATE OR REPLACE VIEW sys.syslanguages
AS
SELECT
    lang_id AS langid,
    CAST(pg_catalog.lower(lang_data_jsonb ->> 'date_format'::TEXT) AS SYS.NCHAR(3)) AS dateformat,
    CAST(lang_data_jsonb -> 'date_first'::TEXT AS SYS.TINYINT) AS datefirst,
    CAST(NULL AS INT) AS upgrade,
    CAST(coalesce(lang_name_mssql, lang_name_pg) AS SYS.SYSNAME) AS name,
    CAST(coalesce(lang_alias_mssql, lang_alias_pg) AS SYS.SYSNAME) AS alias,
    CAST(array_to_string(ARRAY(SELECT jsonb_array_elements_text(lang_data_jsonb -> 'months_names'::TEXT)), ',') AS SYS.NVARCHAR(372)) AS months,
    CAST(array_to_string(ARRAY(SELECT jsonb_array_elements_text(lang_data_jsonb -> 'months_shortnames'::TEXT)),',') AS SYS.NVARCHAR(132)) AS shortmonths,
    CAST(array_to_string(ARRAY(SELECT jsonb_array_elements_text(lang_data_jsonb -> 'days_shortnames'::TEXT)),',') AS SYS.NVARCHAR(217)) AS days,
    CAST(NULL AS INT) AS lcid,
    CAST(NULL AS SMALLINT) AS msglangid
FROM sys.babelfish_syslanguages;
GRANT SELECT ON sys.syslanguages TO PUBLIC;

CREATE OR REPLACE VIEW sys.xml_schema_collections
AS
SELECT
  CAST(NULL AS INT) as xml_collection_id,
  CAST(NULL AS INT) as schema_id,
  CAST(NULL AS INT) as principal_id,
  CAST('sys' AS sys.sysname) as name,
  CAST(NULL as sys.datetime) as create_date,
  CAST(NULL as sys.datetime) as modify_date
WHERE FALSE;
GRANT SELECT ON sys.xml_schema_collections TO PUBLIC;

CREATE OR REPLACE VIEW sys.dm_hadr_database_replica_states
AS
SELECT
   CAST(0 as INT) database_id
  ,CAST(NULL as sys.UNIQUEIDENTIFIER) as group_id
  ,CAST(NULL as sys.UNIQUEIDENTIFIER) as replica_id
  ,CAST(NULL as sys.UNIQUEIDENTIFIER) as group_database_id
  ,CAST(0 as sys.BIT) as is_local
  ,CAST(0 as sys.BIT) as is_primary_replica
  ,CAST(0 as sys.TINYINT) as synchronization_state
  ,CAST('' as sys.nvarchar(60)) as synchronization_state_desc
  ,CAST(0 as sys.BIT) as is_commit_participant
  ,CAST(0 as sys.TINYINT) as synchronization_health
  ,CAST('' as sys.nvarchar(60)) as synchronization_health_desc
  ,CAST(0 as sys.TINYINT) as database_state
  ,CAST('' as sys.nvarchar(60)) as database_state_desc
  ,CAST(0 as sys.BIT) as is_suspended
  ,CAST(0 as sys.TINYINT) as suspend_reason
  ,CAST('' as sys.nvarchar(60)) as suspend_reason_desc
  ,CAST(0.0 as numeric(25,0)) as truncation_lsn
  ,CAST(0.0 as numeric(25,0)) as recovery_lsn
  ,CAST(0.0 as numeric(25,0)) as last_sent_lsn
  ,CAST(NULL as sys.DATETIME) as last_sent_time
  ,CAST(0.0 as numeric(25,0)) as last_received_lsn
  ,CAST(NULL as sys.DATETIME) as last_received_time
  ,CAST(0.0 as numeric(25,0)) as last_hardened_lsn
  ,CAST(NULL as sys.DATETIME) as last_hardened_time
  ,CAST(0.0 as numeric(25,0)) as last_redone_lsn
  ,CAST(NULL as sys.DATETIME) as last_redone_time
  ,CAST(0 as sys.BIGINT) as log_send_queue_size
  ,CAST(0 as sys.BIGINT) as log_send_rate
  ,CAST(0 as sys.BIGINT) as redo_queue_size
  ,CAST(0 as sys.BIGINT) as redo_rate
  ,CAST(0 as sys.BIGINT) as filestream_send_rate
  ,CAST(0.0 as numeric(25,0)) as end_of_log_lsn
  ,CAST(0.0 as numeric(25,0)) as last_commit_lsn
  ,CAST(NULL as sys.DATETIME) as last_commit_time
  ,CAST(0 as sys.BIGINT) as low_water_mark_for_ghosts
  ,CAST(0 as sys.BIGINT) as secondary_lag_seconds
WHERE FALSE;
GRANT SELECT ON sys.dm_hadr_database_replica_states TO PUBLIC;

CREATE OR REPLACE VIEW sys.partition_functions AS
SELECT
  partition_function_name as name,
  function_id,
  CAST('R' as sys.bpchar(2)) as type,
  CAST('RANGE' as sys.nvarchar(60)) as type_desc,
  CAST(ARRAY_LENGTH(range_values, 1)+1 as int) fanout,
  CAST(partition_option as sys.bit) as boundary_value_on_right,
  CAST(0 as sys.bit) as is_system,
  create_date,
  modify_date
FROM
  sys.babelfish_partition_function
WHERE
  dbid = sys.db_id();
GRANT SELECT ON sys.partition_functions TO PUBLIC;

CREATE OR REPLACE VIEW sys.partition_range_values AS
SELECT
  function_id,
  CAST(1 as int) as parameter_id,
  CAST(t.boundary_id as int),
  t.value
FROM
  sys.babelfish_partition_function,
  unnest(range_values) WITH ORDINALITY as t(value, boundary_id)
where
  dbid = sys.db_id();
GRANT SELECT ON sys.partition_range_values TO PUBLIC;

CREATE OR REPLACE VIEW sys.partition_parameters AS
SELECT
  function_id,
  cast(1 as int) as parameter_id,
  st.system_type_id,
  st.max_length,
  st.precision,
  st.scale,
  st.collation_name,
  st.user_type_id
FROM
  sys.babelfish_partition_function pf
INNER JOIN
  sys.types st on (pf.input_parameter_type = st.name and st.user_type_id = st.system_type_id)
WHERE
  dbid = sys.db_id();
GRANT SELECT ON  sys.partition_parameters TO PUBLIC;

CREATE OR REPLACE VIEW sys.partition_schemes AS
SELECT
  partition_scheme_name as name,
  scheme_id as data_space_id,
  CAST('PS' as sys.bpchar(2)) as type,
  CAST('PARTITION_SCHEME' as sys.nvarchar(60)) as type_desc,
  CAST(0 as sys.bit) as is_default,
  CAST(0 as sys.bit) as is_system,
  pf.function_id
FROM
  sys.babelfish_partition_scheme ps
INNER JOIN
  sys.babelfish_partition_function pf ON (pf.partition_function_name = ps.partition_function_name and ps.dbid = pf.dbid)
WHERE
  ps.dbid = sys.db_id();
GRANT SELECT ON sys.partition_schemes TO PUBLIC;

CREATE OR REPLACE VIEW sys.destination_data_spaces as
SELECT
  ps.scheme_id as partition_scheme_id,
  cast(s.n as int) as destination_id,
  cast(1 as int) as data_space_id -- primary filegroup
FROM 
  sys.babelfish_partition_scheme ps
INNER JOIN 
  sys.partition_functions pf ON pf.name = ps.partition_function_name
CROSS JOIN 
  generate_series(1, pf.fanout + cast(ps.next_used as int)) s(n)
WHERE
  ps.dbid = sys.db_id();
GRANT SELECT ON sys.destination_data_spaces TO PUBLIC;

CREATE OR REPLACE VIEW sys.data_spaces
AS
-- entry for [PRIMARY] filegroup
SELECT 
  CAST('PRIMARY' as sys.NVARCHAR(128)) AS name,
  CAST(1 as INT) AS data_space_id,
  CAST('FG' as sys.bpchar(2)) AS type,
  CAST('ROWS_FILEGROUP' as sys.NVARCHAR(60)) AS type_desc,
  CAST(1 as sys.BIT) AS is_default,
  CAST(0 as sys.BIT) AS is_system
UNION ALL
-- entries for Partition Schemes
SELECT
  name,
  data_space_id,
  type,
  type_desc,
  is_default,
  is_system
FROM sys.partition_schemes;
GRANT SELECT ON sys.data_spaces TO PUBLIC;

CREATE OR REPLACE VIEW sys.database_mirroring
AS
SELECT 
  CAST(database_id AS int) AS database_id,
	CAST(NULL AS sys.uniqueidentifier) AS mirroring_guid,
	CAST(NULL AS sys.tinyint) AS mirroring_state,
	CAST(NULL AS sys.nvarchar(60)) AS mirroring_state_desc,
	CAST(NULL AS sys.tinyint) AS mirroring_role,
	CAST(NULL AS sys.nvarchar(60)) AS mirroring_role_desc,
	CAST(NULL AS int) AS mirroring_role_sequence,
	CAST(NULL AS sys.tinyint) as mirroring_safety_level,
	CAST(NULL AS sys.nvarchar(60)) AS mirroring_safety_level_desc,
	CAST(NULL AS int) as mirroring_safety_sequence,
	CAST(NULL AS sys.nvarchar(128)) AS mirroring_partner_name,
	CAST(NULL AS sys.nvarchar(128)) AS mirroring_partner_instance,
	CAST(NULL AS sys.nvarchar(128)) AS mirroring_witness_name,
	CAST(NULL AS sys.tinyint) AS mirroring_witness_state,
	CAST(NULL AS sys.nvarchar(60)) AS mirroring_witness_state_desc,
	CAST(NULL AS numeric(25,0)) AS mirroring_failover_lsn,
	CAST(NULL AS int) AS mirroring_connection_timeout,
	CAST(NULL AS int) AS mirroring_redo_queue,
	CAST(NULL AS sys.nvarchar(60)) AS mirroring_redo_queue_type,
	CAST(NULL AS numeric(25,0)) AS mirroring_end_of_log_lsn,
	CAST(NULL AS numeric(25,0)) AS mirroring_replication_lsn
FROM sys.databases;
GRANT SELECT ON sys.database_mirroring TO PUBLIC;

CREATE OR REPLACE VIEW sys.hash_indexes
AS
SELECT 
  si.object_id,
  si.name,
  si.index_id,
  si.type,
  si.type_desc,
  si.is_unique,
  si.data_space_id,
  si.ignore_dup_key,
  si.is_primary_key,
  si.is_unique_constraint,
  si.fill_factor,
  si.is_padded,
  si.is_disabled,
  si.is_hypothetical,
  si.allow_row_locks,
  si.allow_page_locks,
  si.has_filter,
  si.filter_definition,
  CAST(0 as INT) AS bucket_count,
  si.auto_created
FROM sys.indexes si
WHERE FALSE;
GRANT SELECT ON sys.hash_indexes TO PUBLIC;

CREATE OR REPLACE VIEW sys.filetable_system_defined_objects
AS
SELECT 
  CAST(0 as INT) AS object_id,
  CAST(0 as INT) AS parent_object_id
  WHERE FALSE;
GRANT SELECT ON sys.filetable_system_defined_objects TO PUBLIC;

CREATE OR REPLACE VIEW sys.database_filestream_options
AS
SELECT
  CAST(0 as INT) AS database_id,
  CAST('' as NVARCHAR(255)) AS directory_name,
  CAST(0 as TINYINT) AS non_transacted_access,
  CAST('' as NVARCHAR(60)) AS non_transacted_access_desc
WHERE FALSE;
GRANT SELECT ON sys.database_filestream_options TO PUBLIC;

CREATE OR REPLACE VIEW sys.xml_indexes
AS
SELECT
    CAST(idx.object_id AS INT) AS object_id
  , CAST(idx.name AS sys.sysname) AS name
  , CAST(idx.index_id AS INT)  AS index_id
  , CAST(idx.type AS sys.tinyint) AS type
  , CAST(idx.type_desc AS sys.nvarchar(60)) AS type_desc
  , CAST(idx.is_unique AS sys.bit) AS is_unique
  , CAST(idx.data_space_id AS int) AS data_space_id
  , CAST(idx.ignore_dup_key AS sys.bit) AS ignore_dup_key
  , CAST(idx.is_primary_key AS sys.bit) AS is_primary_key
  , CAST(idx.is_unique_constraint AS sys.bit) AS is_unique_constraint
  , CAST(idx.fill_factor AS sys.tinyint) AS fill_factor
  , CAST(idx.is_padded AS sys.bit) AS is_padded
  , CAST(idx.is_disabled AS sys.bit) AS is_disabled
  , CAST(idx.is_hypothetical AS sys.bit) AS is_hypothetical
  , CAST(idx.allow_row_locks AS sys.bit) AS allow_row_locks
  , CAST(idx.allow_page_locks AS sys.bit) AS allow_page_locks
  , CAST(idx.has_filter AS sys.bit) AS has_filter
  , CAST(idx.filter_definition AS sys.nvarchar) AS filter_definition
  , CAST(idx.auto_created AS sys.bit) AS auto_created
  , CAST(NULL AS INT) AS using_xml_index_id
  , CAST(NULL AS sys.bpchar(1)) AS secondary_type
  , CAST(NULL AS sys.nvarchar(60)) AS secondary_type_desc
  , CAST(0 AS sys.tinyint) AS xml_index_type
  , CAST(NULL AS sys.nvarchar(60)) AS xml_index_type_description
  , CAST(NULL AS INT) AS path_id
FROM  sys.indexes idx
WHERE idx.type = 3; -- 3 is of type XML
GRANT SELECT ON sys.xml_indexes TO PUBLIC;

CREATE OR REPLACE VIEW sys.dm_hadr_cluster
AS
SELECT
   CAST('' as sys.nvarchar(128)) as cluster_name
  ,CAST(0 as sys.tinyint) as quorum_type
  ,CAST('NODE_MAJORITY' as sys.nvarchar(50)) as quorum_type_desc
  ,CAST(0 as sys.tinyint) as quorum_state
  ,CAST('NORMAL_QUORUM' as sys.nvarchar(50)) as quorum_state_desc;
GRANT SELECT ON sys.dm_hadr_cluster TO PUBLIC;

CREATE OR REPLACE VIEW sys.assembly_modules
AS
SELECT 
   CAST(0 as INT) AS object_id,
   CAST(0 as INT) AS assembly_id,
   CAST('' AS SYSNAME) AS assembly_class,
   CAST('' AS SYSNAME) AS assembly_method,
   CAST(0 AS sys.BIT) AS null_on_null_input,
   CAST(0 as INT) AS execute_as_principal_id
   WHERE FALSE;
GRANT SELECT ON sys.assembly_modules TO PUBLIC;

CREATE OR REPLACE VIEW sys.change_tracking_databases
AS
SELECT
   CAST(0 as INT) AS database_id,
   CAST(0 as sys.BIT) AS is_auto_cleanup_on,
   CAST(0 as INT) AS retention_period,
   CAST('' as NVARCHAR(60)) AS retention_period_units_desc,
   CAST(0 as TINYINT) AS retention_period_units
WHERE FALSE;
GRANT SELECT ON sys.change_tracking_databases TO PUBLIC;

CREATE OR REPLACE VIEW sys.database_recovery_status
AS
SELECT
   CAST(0 as INT) AS database_id,
   CAST(NULL as UNIQUEIDENTIFIER) AS database_guid,
   CAST(NULL as UNIQUEIDENTIFIER) AS family_guid,
   CAST(0 as NUMERIC(25,0)) AS last_log_backup_lsn,
   CAST(NULL as UNIQUEIDENTIFIER) AS recovery_fork_guid,
   CAST(NULL as UNIQUEIDENTIFIER) AS first_recovery_fork_guid,
   CAST(0 as NUMERIC(25,0)) AS fork_point_lsn
WHERE FALSE;
GRANT SELECT ON sys.database_recovery_status TO PUBLIC;

CREATE OR REPLACE VIEW sys.fulltext_languages
AS
SELECT 
   CAST(0 as INT) AS lcid,
   CAST('' as SYSNAME) AS name
WHERE FALSE;
GRANT SELECT ON sys.fulltext_languages TO PUBLIC;

CREATE OR REPLACE VIEW sys.fulltext_index_columns
AS
SELECT 
   CAST(0 as INT) AS object_id,
   CAST(0 as INT) AS column_id,
   CAST(0 as INT) AS type_column_id,
   CAST(0 as INT) AS language_id,
   CAST(0 as INT) AS statistical_semantics
WHERE FALSE;
GRANT SELECT ON sys.fulltext_index_columns TO PUBLIC;

CREATE OR REPLACE VIEW sys.selective_xml_index_paths
AS
SELECT 
   CAST(0 as INT) AS object_id,
   CAST(0 as INT) AS index_id,
   CAST(0 as INT) AS path_id,
   CAST('' as NVARCHAR(4000)) AS path,
   CAST('' as SYSNAME) AS name,
   CAST(0 as TINYINT) AS path_type,
   CAST(0 as SYSNAME) AS path_type_desc,
   CAST(0 as INT) AS xml_component_id,
   CAST('' as NVARCHAR(4000)) AS xquery_type_description,
   CAST(0 as sys.BIT) AS is_xquery_type_inferred,
   CAST(0 as SMALLINT) AS xquery_max_length,
   CAST(0 as sys.BIT) AS is_xquery_max_length_inferred,
   CAST(0 as sys.BIT) AS is_node,
   CAST(0 as TINYINT) AS system_type_id,
   CAST(0 as TINYINT) AS user_type_id,
   CAST(0 as SMALLINT) AS max_length,
   CAST(0 as TINYINT) AS precision,
   CAST(0 as TINYINT) AS scale,
   CAST('' as SYSNAME) AS collation_name,
   CAST(0 as sys.BIT) AS is_singleton
WHERE FALSE;
GRANT SELECT ON sys.selective_xml_index_paths TO PUBLIC;

CREATE OR REPLACE VIEW sys.spatial_indexes
AS
SELECT 
   object_id,
   name,
   index_id,
   type,
   type_desc,
   is_unique,
   data_space_id,
   ignore_dup_key,
   is_primary_key,
   is_unique_constraint,
   fill_factor,
   is_padded,
   is_disabled,
   is_hypothetical,
   allow_row_locks,
   allow_page_locks,
   CAST(1 as TINYINT) AS spatial_index_type,
   CAST('' as NVARCHAR(60)) AS spatial_index_type_desc,
   CAST('' as SYSNAME) AS tessellation_scheme,
   has_filter,
   filter_definition,
   auto_created
FROM sys.indexes WHERE FALSE;
GRANT SELECT ON sys.spatial_indexes TO PUBLIC;

CREATE OR REPLACE VIEW sys.filetables
AS
SELECT 
   CAST(0 AS INT) AS object_id,
   CAST(0 AS sys.BIT) AS is_enabled,
   CAST('' AS sys.VARCHAR(255)) AS directory_name,
   CAST(0 AS INT) AS filename_collation_id,
   CAST('' AS sys.VARCHAR) AS filename_collation_name
   WHERE FALSE;
GRANT SELECT ON sys.filetables TO PUBLIC;

CREATE OR REPLACE VIEW sys.registered_search_property_lists
AS
SELECT 
   CAST(0 AS INT) AS property_list_id,
   CAST('' AS SYSNAME) AS name,
   CAST(NULL AS DATETIME) AS create_date,
   CAST(NULL AS DATETIME) AS modify_date,
   CAST(0 AS INT) AS principal_id
WHERE FALSE;
GRANT SELECT ON sys.registered_search_property_lists TO PUBLIC;

CREATE OR REPLACE VIEW sys.filegroups
AS
SELECT 
   CAST(ds.name AS sys.NVARCHAR(128)),
   CAST(ds.data_space_id AS INT),
   CAST(ds.type AS sys.BPCHAR(2)) COLLATE sys.database_default,
   CAST(ds.type_desc AS sys.NVARCHAR(60)),
   CAST(ds.is_default AS sys.BIT),
   CAST(ds.is_system AS sys.BIT),
   CAST(NULL as sys.UNIQUEIDENTIFIER) AS filegroup_guid,
   CAST(0 as INT) AS log_filegroup_id,
   CAST(0 as sys.BIT) AS is_read_only,
   CAST(0 as sys.BIT) AS is_autogrow_all_files
FROM sys.data_spaces ds WHERE type = 'FG';
GRANT SELECT ON sys.filegroups TO PUBLIC;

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


CREATE OR REPLACE VIEW sys.change_tracking_tables
AS
SELECT 
   CAST(0 as INT) AS object_id,
   CAST(0 as sys.BIT) AS is_track_columns_updated_on,
   CAST(0 AS sys.BIGINT) AS begin_version,
   CAST(0 AS sys.BIGINT) AS cleanup_version,
   CAST(0 AS sys.BIGINT) AS min_valid_version
   WHERE FALSE;
GRANT SELECT ON sys.change_tracking_tables TO PUBLIC;


CREATE OR REPLACE VIEW sys.fulltext_catalogs
AS
SELECT 
   CAST(0 as INT) AS fulltext_catalog_id,
   CAST('' as SYSNAME) AS name,
   CAST('' as NVARCHAR(260)) AS path,
   CAST(0 as sys.BIT) AS is_default,
   CAST(0 as sys.BIT) AS is_accent_sensitivity_on,
   CAST(0 as INT) AS data_space_id,
   CAST(0 as INT) AS file_id,
   CAST(0 as INT) AS principal_id,
   CAST(2 as sys.BIT) AS is_importing
WHERE FALSE;
GRANT SELECT ON sys.fulltext_catalogs TO PUBLIC;

CREATE OR REPLACE VIEW sys.fulltext_stoplists
AS
SELECT 
   CAST(0 as INT) AS stoplist_id,
   CAST('' as SYSNAME) AS name,
   CAST(NULL as DATETIME) AS create_date,
   CAST(NULL as DATETIME) AS modify_date,
   CAST(0 as INT) AS Principal_id
WHERE FALSE;
GRANT SELECT ON sys.fulltext_stoplists TO PUBLIC;

CREATE OR REPLACE VIEW sys.fulltext_indexes
AS
SELECT 
   CAST(0 as INT) AS object_id,
   CAST(0 as INT) AS unique_index_id,
   CAST(0 as INT) AS fulltext_catalog_id,
   CAST(0 as sys.BIT) AS is_enabled,
   CAST('O' as sys.BPCHAR(1)) AS change_tracking_state,
   CAST('' as sys.NVARCHAR(60)) AS change_tracking_state_desc,
   CAST(0 as sys.BIT) AS has_crawl_completed,
   CAST('' as sys.BPCHAR(1)) AS crawl_type,
   CAST('' as sys.NVARCHAR(60)) AS crawl_type_desc,
   CAST(NULL as sys.DATETIME) AS crawl_start_date,
   CAST(NULL as sys.DATETIME) AS crawl_end_date,
   CAST(NULL as BINARY(8)) AS incremental_timestamp,
   CAST(0 as INT) AS stoplist_id,
   CAST(0 as INT) AS data_space_id,
   CAST(0 as INT) AS property_list_id
WHERE FALSE;
GRANT SELECT ON sys.fulltext_indexes TO PUBLIC;

CREATE OR REPLACE VIEW sys.synonyms
AS
SELECT 
    CAST(obj.name as sys.sysname) AS name
  , CAST(obj.object_id as int) AS object_id
  , CAST(obj.principal_id as int) AS principal_id
  , CAST(obj.schema_id as int) AS schema_id
  , CAST(obj.parent_object_id as int) AS parent_object_id
  , CAST(obj.type as sys.bpchar(2)) AS type
  , CAST(obj.type_desc as sys.nvarchar(60)) AS type_desc
  , CAST(obj.create_date as sys.datetime) as create_date
  , CAST(obj.modify_date as sys.datetime) as modify_date
  , CAST(obj.is_ms_shipped as sys.bit) as is_ms_shipped
  , CAST(obj.is_published as sys.bit) as is_published
  , CAST(obj.is_schema_published as sys.bit) as is_schema_published
  , CAST('' as sys.nvarchar(1035)) AS base_object_name
FROM sys.objects obj
WHERE type='SN';
GRANT SELECT ON sys.synonyms TO PUBLIC;
  
CREATE OR REPLACE VIEW sys.plan_guides
AS
SELECT 
    CAST(0 as int) AS plan_guide_id
  , CAST('' as sys.sysname) AS name
  , CAST(NULL as sys.datetime) as create_date
  , CAST(NULL as sys.datetime) as modify_date
  , CAST(0 as sys.bit) as is_disabled
  , CAST('' as sys.nvarchar) AS query_text
  , CAST(0 as sys.tinyint) AS scope_type
  , CAST('' as sys.nvarchar(60)) AS scope_type_desc
  , CAST(0 as int) AS scope_type_id
  , CAST('' as sys.nvarchar) AS scope_batch
  , CAST('' as sys.nvarchar) AS parameters
  , CAST('' as sys.nvarchar) AS hints
WHERE FALSE;
GRANT SELECT ON sys.plan_guides TO PUBLIC;

CREATE OR REPLACE VIEW sys.spatial_index_tessellations 
AS
SELECT 
    CAST(0 as int) AS object_id
  , CAST(0 as int) AS index_id
  , CAST('' as sys.sysname) AS tessellation_scheme
  , CAST(0 as float(53)) AS bounding_box_xmin
  , CAST(0 as float(53)) AS bounding_box_ymin
  , CAST(0 as float(53)) AS bounding_box_xmax
  , CAST(0 as float(53)) AS bounding_box_ymax
  , CAST(0 as smallint) as level_1_grid
  , CAST('' as sys.nvarchar(60)) AS level_1_grid_desc
  , CAST(0 as smallint) as level_2_grid
  , CAST('' as sys.nvarchar(60)) AS level_2_grid_desc
  , CAST(0 as smallint) as level_3_grid
  , CAST('' as sys.nvarchar(60)) AS level_3_grid_desc
  , CAST(0 as smallint) as level_4_grid
  , CAST('' as sys.nvarchar(60)) AS level_4_grid_desc
  , CAST(0 as int) as cells_per_object
WHERE FALSE;
GRANT SELECT ON sys.spatial_index_tessellations TO PUBLIC;

CREATE OR REPLACE VIEW sys.asymmetric_keys
AS
SELECT 
    CAST('' as sys.sysname) AS name
  , CAST(0 as sys.int) AS principal_id
  , CAST(0 as sys.int) AS asymmetric_key_id
  , CAST('a' as sys.bpchar(2)) AS pvt_key_encryption_type
  , CAST('' as sys.nvarchar(60)) AS pvt_key_encryption_type_desc
  , CAST(null as sys.varbinary(32)) as thumbprint
  , CAST('a' as sys.bpchar(2)) AS algorithm
  , CAST('' as sys.nvarchar(60)) AS algorithm_desc
  , CAST(0 as sys.int) AS key_length
  , CAST(null as sys.varbinary(85)) as sid
  , CAST('' as sys.nvarchar(128)) AS string_sid
  , CAST(NULL as sys.varbinary(8000)) AS public_key
  , CAST('' as sys.nvarchar(260)) AS attested_by
  , CAST('' as sys.nvarchar(120)) AS provider_type
  , CAST(NULL as sys.UNIQUEIDENTIFIER) as cryptographic_provider_guid
  , CAST(NULL AS sys.sql_variant) AS cryptographic_provider_algid
  
WHERE FALSE;
GRANT SELECT ON sys.asymmetric_keys TO PUBLIC;

CREATE OR REPLACE VIEW sys.certificates
AS
SELECT 
    CAST('' as sys.sysname) AS name
  , CAST(0 as sys.int) AS principal_id
  , CAST(0 as sys.int) AS asymmetric_key_id
  , CAST('a' as sys.bpchar(2)) AS pvt_key_encryption_type
  , CAST('' as sys.nvarchar(60)) AS pvt_key_encryption_type_desc
  , CAST(0 as sys.bit) AS is_active_for_begin_dialog
  , CAST('' as sys.nvarchar(442)) AS issuer_name
  , CAST('' as sys.nvarchar(64)) AS cert_serial_number
  , CAST(null as sys.varbinary(85)) as sid
  , CAST('' as sys.nvarchar(128)) AS string_sid
  , CAST('' as sys.nvarchar(4000)) AS subject
  , CAST('' as sys.datetime) AS expiry_date
  , CAST('' as sys.datetime) AS start_date
  , CAST(null as sys.varbinary(32)) as thumbprint
  , CAST('' as sys.nvarchar(260)) as attested_by
  , CAST('' as sys.datetime) AS pvt_key_last_backup_date
  , CAST(0 AS sys.int) AS key_length
  
WHERE FALSE;
GRANT SELECT ON sys.certificates TO PUBLIC;

CREATE OR REPLACE VIEW sys.all_parameters
AS
SELECT
    CAST(ss.p_oid AS INT) AS object_id
  , CAST(COALESCE(ss.proargnames[(ss.x).n], '') AS sys.SYSNAME) AS name
  , CAST(
      CASE 
        WHEN is_out_scalar = 1 THEN 0 -- param_id = 0 for output of scalar function
        ELSE (ss.x).n
      END 
    AS INT) AS parameter_id
  -- 'system_type_id' is specified as type INT here, and not TINYINT per SQL Server documentation.
  -- This is because the IDs of system type values generated by
  -- Babelfish installation will exceed the size of TINYINT
  , CAST(st.system_type_id AS INT) AS system_type_id
  , CAST(st.user_type_id AS INT) AS user_type_id
  , CAST( 
      CASE
        WHEN st.is_table_type = 1 THEN -1 -- TVP case
        WHEN st.is_user_defined = 1 THEN st.max_length -- UDT case
        ELSE sys.tsql_type_max_length_helper(st.name, t.typlen, typmod, true, true)
      END
    AS smallint) AS max_length
  , CAST(
      CASE
        WHEN st.is_table_type = 1 THEN 0 -- TVP case
        WHEN st.is_user_defined = 1  THEN st.precision -- UDT case
        ELSE sys.tsql_type_precision_helper(st.name, typmod)
      END
    AS sys.tinyint) AS precision
  , CAST(
      CASE 
        WHEN st.is_table_type = 1 THEN 0 -- TVP case
        WHEN st.is_user_defined = 1  THEN st.scale
        ELSE sys.tsql_type_scale_helper(st.name, typmod,false)
      END
    AS sys.tinyint) AS scale
  , CAST(
      CASE
        WHEN is_out_scalar = 1 THEN 1 -- Output of a scalar function
        WHEN ss.proargmodes[(ss.x).n] in ('o', 'b', 't') THEN 1
        ELSE 0
      END 
    AS sys.bit) AS is_output
  , CAST(0 AS sys.bit) AS is_cursor_ref
  , CAST(0 AS sys.bit) AS has_default_value
  , CAST(0 AS sys.bit) AS is_xml_document
  , CAST(NULL AS sys.sql_variant) AS default_value
  , CAST(0 AS int) AS xml_collection_id
  , CAST(0 AS sys.bit) AS is_readonly
  , CAST(1 AS sys.bit) AS is_nullable
  , CAST(NULL AS int) AS encryption_type
  , CAST(NULL AS sys.nvarchar(64)) AS encryption_type_desc
  , CAST(NULL AS sys.sysname) AS encryption_algorithm_name
  , CAST(NULL AS int) AS column_encryption_key_id
  , CAST(NULL AS sys.sysname) AS column_encryption_key_database_name
FROM pg_type t
  INNER JOIN sys.types st ON st.user_type_id = t.oid
  INNER JOIN 
  (
    SELECT
      p.oid AS p_oid,
      p.proargnames,
      p.proargmodes,
      p.prokind,
      json_extract_path(CAST(p.probin as json), 'typmod_array') AS typmod_array,
      information_schema._pg_expandarray(
      COALESCE(p.proallargtypes,
        CASE 
          WHEN p.prokind = 'f' THEN (CAST( p.proargtypes AS oid[]) || p.prorettype) -- Adds return type if not present on proallargtypes
          ELSE CAST(p.proargtypes AS oid[])
        END
      )) AS x
    FROM pg_proc p
    WHERE (
      p.pronamespace in (select schema_id from sys.schemas union all select oid from pg_namespace where nspname = 'sys')
      AND (pg_has_role(p.proowner, 'USAGE') OR has_function_privilege(p.oid, 'EXECUTE'))
      AND p.probin like '{%typmod_array%}') -- Needs to have a typmod array in JSON format
  ) ss ON t.oid = (ss.x).x,
  COALESCE(pg_get_function_result(ss.p_oid), '') AS return_type,
  CAST(ss.typmod_array->>(ss.x).n-1 AS INT) AS typmod, 
  CAST(
    CASE
      WHEN ss.prokind = 'f' AND ss.proargnames[(ss.x).n] IS NULL THEN 1 -- checks if param is output of scalar function
      ELSE 0
    END 
  AS INT) AS is_out_scalar
WHERE ( -- If it is a Table function, we only want the inputs
      return_type NOT LIKE 'TABLE(%' OR 
      (return_type LIKE 'TABLE(%' AND ss.proargmodes[(ss.x).n] = 'i'));
GRANT SELECT ON sys.all_parameters TO PUBLIC;

CREATE OR REPLACE VIEW sys.numbered_procedures
AS
SELECT 
    CAST(0 as int) AS object_id
  , CAST(0 as smallint) AS procedure_number
  , CAST('' as sys.nvarchar) AS definition
WHERE FALSE; -- This condition will ensure that the view is empty
GRANT SELECT ON sys.numbered_procedures TO PUBLIC;

-- BABEL-3325: Revisit once DDL and/or CREATE EVENT NOTIFICATION is supported
CREATE OR REPLACE VIEW sys.events 
AS
SELECT 
  CAST(pt.oid as int) AS object_id
  , CAST(
      CASE 
        WHEN tr.event_manipulation='INSERT' THEN 1
        WHEN tr.event_manipulation='UPDATE' THEN 2
        WHEN tr.event_manipulation='DELETE' THEN 3
        ELSE 1
      END as int
  ) AS type
  , CAST(tr.event_manipulation as sys.nvarchar(60)) AS type_desc
  , CAST(1 as sys.bit) AS  is_trigger_event
  , CAST(null as int) AS event_group_type
  , CAST(null as sys.nvarchar(60)) AS event_group_type_desc
FROM information_schema.triggers tr
JOIN pg_catalog.pg_namespace np ON tr.event_object_schema = np.nspname COLLATE sys.database_default
JOIN pg_class pc ON pc.relname = tr.event_object_table COLLATE sys.database_default AND pc.relnamespace = np.oid
JOIN pg_trigger pt ON pt.tgrelid = pc.oid AND tr.trigger_name = pt.tgname COLLATE sys.database_default
AND has_table_privilege(pc.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER');
GRANT SELECT ON sys.events TO PUBLIC;

CREATE OR REPLACE VIEW sys.server_permissions AS 
WITH super_user AS (SELECT datdba AS super_user FROM pg_database WHERE datname = CURRENT_DATABASE()) 
SELECT 
CAST(100 AS sys.tinyint) AS class,
CAST('SERVER' AS sys.nvarchar(60)) AS class_desc,
CAST(0 AS int) AS major_id,
CAST(0 AS int) AS minor_id,
CAST(Base.oid AS INT) AS grantee_principal_id,
CAST((SELECT super_user FROM super_user) AS INT) AS grantor_principal_id,
CAST('COSQ' AS sys.BPCHAR(4)) AS type,
CAST('CONNECT SQL' AS sys.nvarchar(128)) AS permission_name,
CAST('G' AS sys.BPCHAR(1)) AS state,
CAST('GRANT' AS sys.nvarchar(60)) AS state_desc 
FROM pg_catalog.pg_roles AS Base 
INNER JOIN sys.babelfish_authid_login_ext AS Ext ON Base.rolname = Ext.rolname 
WHERE(pg_has_role(sys.suser_id(), 'sysadmin'::TEXT, 'MEMBER')
  OR pg_has_role(sys.suser_id(), 'securityadmin'::TEXT, 'MEMBER')
  OR pg_has_role(sys.suser_id(), Ext.rolname, 'MEMBER')
  OR Base.rolname = (SELECT pg_get_userbyid(super_user) FROM super_user) COLLATE sys.database_default)
  AND Ext.type IN ('S', 'U') 
UNION ALL 
SELECT 
CAST(105 AS sys.tinyint) AS class,
CAST('ENDPOINT' AS sys.nvarchar(60)) AS class_desc,
CAST(4 AS int) AS major_id,
CAST(0 AS int) AS minor_id,
CAST(2 AS INT) AS grantee_principal_id,
CAST((SELECT super_user FROM super_user) AS INT) AS grantor_principal_id,
CAST('CO' AS sys.BPCHAR(4)) AS type,
CAST('CONNECT' AS sys.nvarchar(128)) AS permission_name,
CAST('G' AS sys.BPCHAR(1)) AS state,
CAST('GRANT' AS sys.nvarchar(60)) AS state_desc;
GRANT SELECT ON sys.server_permissions TO PUBLIC;

CREATE OR REPLACE VIEW sys.credentials 
AS
SELECT
  CAST(NULL as INT) AS credential_id,
  CAST(NULL as sys.sysname) AS name,
  CAST(NULL as sys.nvarchar(4000)) AS credential_identity,
  CAST(NULL as sys.datetime) AS create_date,
  CAST(NULL as sys.datetime) AS modify_date,
  CAST(NULL as sys.nvarchar(100)) AS target_type,
  CAST(NULL as INT) AS target_id
WHERE FALSE;
GRANT SELECT ON sys.credentials TO PUBLIC;

CREATE OR REPLACE VIEW sys.sql_logins AS 
WITH super_user AS (SELECT pg_get_userbyid(datdba) COLLATE sys.database_default AS super_user FROM pg_database WHERE datname = CURRENT_DATABASE())
SELECT
  CAST(Ext.orig_loginname AS sys.SYSNAME) AS name,
  CAST(Base.oid AS INT) AS principal_id,
  CAST(CAST(Base.oid AS INT) AS sys.varbinary(85)) AS sid,
  CAST('S' AS sys.BPCHAR(1)) AS type,
  CAST('SQL_LOGIN' AS sys.NVARCHAR(60)) AS type_desc,
  CAST(Ext.is_disabled AS INT) AS is_disabled,
  CAST(Ext.create_date AS SYS.DATETIME) AS create_date,
  CAST(Ext.modify_date AS SYS.DATETIME) AS modify_date,
  CAST(Ext.default_database_name AS SYS.SYSNAME) AS default_database_name,
  CAST(Ext.default_language_name AS SYS.SYSNAME) AS default_language_name,
  CAST(Ext.credential_id AS INT) AS credential_id,
  CAST(
    CASE
      WHEN Ext.orig_loginname = (SELECT super_user FROM super_user) THEN 0
      ELSE 1
    END
  AS sys.BIT) AS is_policy_checked,
  CAST(0 AS sys.BIT) AS is_expiration_checked,
  CAST(NULL AS sys.varbinary(256)) AS password_hash 
FROM pg_catalog.pg_roles AS Base 
INNER JOIN sys.babelfish_authid_login_ext AS Ext ON Base.rolname = Ext.rolname 
WHERE(pg_has_role(sys.suser_id(), 'sysadmin'::TEXT, 'MEMBER')
  OR pg_has_role(sys.suser_id(), 'securityadmin'::TEXT, 'MEMBER')
  OR Ext.orig_loginname = sys.suser_name()
  OR Ext.orig_loginname = (SELECT super_user FROM super_user))
  AND Ext.type = 'S';
GRANT SELECT ON sys.sql_logins TO PUBLIC;

CREATE OR REPLACE VIEW sys.trigger_events
AS
SELECT
  CAST(e.object_id as int) AS object_id,
  CAST(e.type as int) AS type,
  CAST(e.type_desc as sys.nvarchar(60)) AS type_desc,
  CAST(0 as sys.bit) AS is_first,
  CAST(0 as sys.bit) AS is_last,
  CAST(null as int) AS event_group_type,
  CAST(null as sys.nvarchar(60)) AS event_group_type_desc,
  CAST(e.is_trigger_event as sys.bit) AS is_trigger_event
FROM sys.events e
WHERE e.is_trigger_event = 1;
GRANT SELECT ON sys.trigger_events TO PUBLIC;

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

-- Note that: sys.partitions also list the entries for non-partitioned
-- tables/indexes apart from partitioned tables/indexes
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

CREATE OR REPLACE VIEW sys.servers
AS
SELECT
  CAST(f.oid as int) AS server_id,
  CAST(f.srvname as sys.sysname) AS name,
  CAST('' as sys.sysname) AS product,
  CAST('tds_fdw' as sys.sysname) AS provider,
  CAST((select PG_CATALOG.string_agg(
                  case
                  when option like 'servername=%%' then substring(option, 12)
                  else NULL
                  end, ',')
          from unnest(f.srvoptions) as option) as sys.nvarchar(4000)) AS data_source,
  CAST(NULL as sys.nvarchar(4000)) AS location,
  CAST(NULL as sys.nvarchar(4000)) AS provider_string,
  CAST((select PG_CATALOG.string_agg(
                  case
                  when option like 'database=%%' then substring(option, 10)
                  else NULL
                  end, ',')
          from unnest(f.srvoptions) as option) as sys.sysname) AS catalog,
  CAST(s.connect_timeout as int) AS connect_timeout,
  CAST(s.query_timeout as int) AS query_timeout,
  CAST(1 as sys.bit) AS is_linked,
  CAST(0 as sys.bit) AS is_remote_login_enabled,
  CAST(0 as sys.bit) AS is_rpc_out_enabled,
  CAST(1 as sys.bit) AS is_data_access_enabled,
  CAST(0 as sys.bit) AS is_collation_compatible,
  CAST(1 as sys.bit) AS uses_remote_collation,
  CAST(NULL as sys.sysname) AS collation_name,
  CAST(0 as sys.bit) AS lazy_schema_validation,
  CAST(0 as sys.bit) AS is_system,
  CAST(0 as sys.bit) AS is_publisher,
  CAST(0 as sys.bit) AS is_subscriber,
  CAST(0 as sys.bit) AS is_distributor,
  CAST(0 as sys.bit) AS is_nonsql_subscriber,
  CAST(1 as sys.bit) AS is_remote_proc_transaction_promotion_enabled,
  CAST(NULL as sys.datetime) AS modify_date,
  CAST(0 as sys.bit) AS is_rda_server
FROM pg_foreign_server AS f
LEFT JOIN pg_foreign_data_wrapper AS w ON f.srvfdw = w.oid
LEFT JOIN sys.babelfish_server_options AS s on f.srvname = s.servername
WHERE w.fdwname = 'tds_fdw';
GRANT SELECT ON sys.servers TO PUBLIC;

CREATE OR REPLACE VIEW sys.linked_logins
AS
SELECT
  CAST(u.srvid as int) AS server_id,
  CAST(0 as int) AS local_principal_id,
  CAST(0 as sys.bit) AS uses_self_credential,
  CAST((select PG_CATALOG.string_agg(
                  case
                  when option like 'username=%%' then substring(option, 10)
                  else NULL
                  end, ',')
          from unnest(u.umoptions) as option) as sys.sysname) AS remote_name,
  CAST(NULL as sys.datetime) AS modify_date
FROM pg_user_mappings AS U
LEFT JOIN pg_foreign_server AS f ON u.srvid = f.oid
LEFT JOIN pg_foreign_data_wrapper AS w ON f.srvfdw = w.oid
WHERE w.fdwname = 'tds_fdw';
GRANT SELECT ON sys.linked_logins TO PUBLIC;

CREATE OR REPLACE VIEW sys.sql_expression_dependencies
AS
SELECT
    CAST(0 as INT) AS referencing_id,
    CAST(0 as INT) AS referencing_minor_id,
    CAST(0 as sys.TINYINT) AS referencing_class,
    CAST('' as NVARCHAR(60)) AS referencing_class_desc,
    CAST(0 as sys.BIT) AS is_schema_bound_reference,
    CAST(0 as sys.TINYINT) AS referenced_class,
    CAST('' as NVARCHAR(60)) AS referenced_class_desc,
    CAST('' as SYSNAME) AS referenced_server_name,
    CAST('' as SYSNAME) AS referenced_database_name,
    CAST('' as SYSNAME) AS referenced_schema_name,
    CAST('' as SYSNAME) AS referenced_entity_name,
    CAST(0 as INT) AS referenced_id,
    CAST(0 as INT) AS referenced_minor_id,
    CAST(0 as sys.BIT) AS is_caller_dependent,
    CAST(0 as sys.BIT) AS is_ambiguous
WHERE FALSE;
GRANT SELECT ON sys.sql_expression_dependencies TO PUBLIC;

CREATE OR REPLACE VIEW sys.database_permissions
AS
SELECT
    CAST(0 as sys.tinyint) AS class,
    CAST('' as sys.NVARCHAR(60)) AS class_desc,
    CAST(0 as sys.int) AS major_id,
    CAST(0 as sys.int) AS minor_id,
    CAST(0 as sys.int) AS grantee_principal_id,
    CAST(0 as sys.int) AS grantor_principal_id,
    CAST('a' as sys.BPCHAR(4)) AS type,
    CAST('' as sys.NVARCHAR(128)) AS permission_name,
    CAST('G' as sys.BPCHAR(1)) AS state,
    CAST('' as sys.NVARCHAR(60)) AS state_desc
WHERE FALSE;
GRANT SELECT ON sys.database_permissions TO PUBLIC;

CREATE OR REPLACE VIEW sys.availability_replicas 
AS SELECT  
    CAST(NULL as sys.UNIQUEIDENTIFIER) AS replica_id
    , CAST(NULL as sys.UNIQUEIDENTIFIER) AS group_id
    , CAST(0 as INT) AS replica_metadata_id
    , CAST(NULL as sys.NVARCHAR(256)) AS replica_server_name
    , CAST(NULL as sys.VARBINARY(85)) AS owner_sid
    , CAST(NULL as sys.NVARCHAR(128)) AS endpoint_url
    , CAST(0 as sys.TINYINT) AS availability_mode
    , CAST(NULL as sys.NVARCHAR(60)) AS availability_mode_desc
    , CAST(0 as sys.TINYINT) AS failover_mode
    , CAST(NULL as sys.NVARCHAR(60)) AS failover_mode_desc
    , CAST(0 as INT) AS session_timeout
    , CAST(0 as sys.TINYINT) AS primary_role_allow_connections
    , CAST(NULL as sys.NVARCHAR(60)) AS primary_role_allow_connections_desc
    , CAST(0 as sys.TINYINT) AS secondary_role_allow_connections
    , CAST(NULL as sys.NVARCHAR(60)) AS secondary_role_allow_connections_desc
    , CAST(NULL as sys.DATETIME) AS create_date
    , CAST(NULL as sys.DATETIME) AS modify_date
    , CAST(0 as INT) AS backup_priority
    , CAST(NULL as sys.NVARCHAR(256)) AS read_only_routing_url
    , CAST(NULL as sys.NVARCHAR(256)) AS read_write_routing_url
    , CAST(0 as sys.TINYINT) AS seeding_mode
    , CAST(NULL as sys.NVARCHAR(60)) AS seeding_mode_desc
WHERE FALSE;
GRANT SELECT ON sys.availability_replicas TO PUBLIC;

CREATE OR REPLACE VIEW sys.availability_groups 
AS SELECT  
    CAST(NULL as sys.UNIQUEIDENTIFIER) AS group_id
    , CAST(NULL as sys.SYSNAME) AS name
    , CAST(NULL as sys.NVARCHAR(40)) AS resource_id
    , CAST(NULL as sys.NVARCHAR(40)) AS resource_group_id
    , CAST(0 as INT) AS failure_condition_level
    , CAST(0 as INT) AS health_check_timeout
    , CAST(0 as sys.TINYINT) AS automated_backup_preference
    , CAST(NULL as sys.NVARCHAR(60)) AS automated_backup_preference_desc
    , CAST(0 as SMALLINT) AS version
    , CAST(0 as sys.BIT) AS basic_features
    , CAST(0 as sys.BIT) AS dtc_support
    , CAST(0 as sys.BIT) AS db_failover
    , CAST(0 as sys.BIT) AS is_distributed
    , CAST(0 as sys.TINYINT) AS cluster_type
    , CAST(NULL as sys.NVARCHAR(60)) AS cluster_type_desc
    , CAST(0 as INT) AS required_synchronized_secondaries_to_commit
    , CAST(0 as sys.BIGINT) AS sequence_number
    , CAST(0 as sys.BIT) AS is_contained
WHERE FALSE;
GRANT SELECT ON sys.availability_groups TO PUBLIC;

CREATE OR REPLACE VIEW sys.sequences 
AS SELECT 
    so.*,
    CAST(0 as sys.sql_variant) AS start_value
    , CAST(0 as sys.sql_variant) AS increment
    , CAST(0 as sys.sql_variant) AS minimum_value
    , CAST(0 as sys.sql_variant) AS maximum_value
    , CAST(0 as sys.BIT) AS is_cycling
    , CAST(0 as sys.BIT) AS is_cached
    , CAST(0 as INT) AS cache_size
    , CAST(0 as INT) AS system_type_id
    , CAST(0 as INT) AS user_type_id
    , CAST(0 as sys.TINYINT) AS precision
    , CAST(0 as sys.TINYINT) AS scale
    , CAST(0 as sys.sql_variant) AS current_value
    , CAST(0 as sys.BIT) AS is_exhausted
    , CAST(0 as sys.sql_variant) AS last_used_value
FROM sys.objects so
WHERE FALSE;
GRANT SELECT ON sys.sequences TO PUBLIC;

CREATE OR REPLACE VIEW sys.time_zone_info AS
SELECT 
    -- Mapping PostgreSQL timezone names to Windows format names
    CAST(pg_catalog.initcap(sys.pltsql_timezone_mapping_pg_to_windows(name)) AS sys.nvarchar(128))
    AS name,
    CAST(
      CASE 
          WHEN utc_offset < INTERVAL '00:00:00' THEN 
              '-' || pg_catalog.RIGHT('0' || CAST(pg_catalog.ABS(EXTRACT(HOUR FROM utc_offset)) AS VARCHAR(2)), 2) || ':' ||
              pg_catalog.RIGHT('0' || CAST(pg_catalog.ABS(EXTRACT(MINUTE FROM utc_offset)) AS VARCHAR(2)), 2)
          ELSE 
              '+' || pg_catalog.RIGHT('0' || CAST(EXTRACT(HOUR FROM utc_offset) AS VARCHAR(2)), 2) || ':' || 
              pg_catalog.RIGHT('0' || CAST(EXTRACT(MINUTE FROM utc_offset) AS VARCHAR(2)), 2)
      END AS sys.NVARCHAR(12)
    ) AS current_utc_offset,
    -- Converting boolean is_dst to bit (0/1)
    CAST(
        CASE 
            WHEN is_dst = true THEN 1
            ELSE 0
        END AS sys.BIT
    ) AS is_currently_dst
FROM pg_catalog.pg_timezone_names
WHERE sys.pltsql_timezone_mapping_pg_to_windows(name) IS NOT NULL
ORDER BY name;
GRANT SELECT ON sys.time_zone_info TO PUBLIC;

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

/* Server state: views */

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

/* End of server state: views */

SELECT * FROM sys.configurations ORDER BY configuration_id;
GO

-- Verify the sql variant of the all the rows in sys.configurations
SELECT count(*) FROM sys.configurations 
WHERE 
        SQL_VARIANT_PROPERTY(configuration_id, 'BaseType') != 'int' OR
        SQL_VARIANT_PROPERTY(name, 'BaseType') != 'nvarchar' OR
        SQL_VARIANT_PROPERTY(value, 'BaseType') != 'int' OR
        SQL_VARIANT_PROPERTY(minimum, 'BaseType') != 'int' OR
        SQL_VARIANT_PROPERTY(maximum, 'BaseType') != 'int' OR
        SQL_VARIANT_PROPERTY(value_in_use, 'BaseType') != 'int' OR
        SQL_VARIANT_PROPERTY(description, 'BaseType') != 'nvarchar' OR
        SQL_VARIANT_PROPERTY(is_dynamic, 'BaseType') != 'bit' OR
        SQL_VARIANT_PROPERTY(is_advanced, 'BaseType') != 'bit';
GO

SELECT * FROM sys.syscurconfigs ORDER BY config;
GO

-- syscurconfigs should also exist in dbo schema
select * from dbo.SySCuRConFIgS ORDER BY config;
go

CREATE DATABASE DB1;
GO

-- In case of cross-db, syscurconfigs should also exist in dbo schema
SELECT * FROM db1.sys.SySCuRConFIgS ORDER BY config;
GO

SELECT * FROM db1.dbo.SySCuRConFIgS ORDER BY config;
GO

SELECT * FROM sys.sysconfigures ORDER BY config;
GO

-- sysconfigures should also exist in dbo schema
select * from dbo.SySConFIGuReS ORDER BY config;
go

-- In case of cross-db, sysconfigures should also exist in dbo schema
SELECT * FROM db1.sys.SySConFIGuReS ORDER BY config;
GO

SELECT * FROM db1.dbo.SySConFIGuReS ORDER BY config;
GO

SELECT * FROM sys.babelfish_configurations ORDER BY configuration_id;
GO

INSERT INTO sys.babelfish_configurations
     VALUES (1234,
             'testing',
             1,
             0,
             0,
             1,
             'asdf',
             sys.bitin('1'),
             sys.bitin('0'),
             'testing',
             'testing'
             );
GO

-- These below test cases are just to validate the schema rewrite from dbo to sys in different scenarios.
select (select count(*) from DbO.SySConFIGuReS) as x, (select count(*) from [DbO].SySCuRConFIgS) as y;
go

select count(*) from DbO.SySConFIGuReS x inner join [DbO].SySCuRConFIgS y on x.value=y.value;
go

DROP DATABASE DB1;
GO

CREATE DATABASE DB1 COLLATE BBF_Unicode_CP1_CI_AI;
GO

-- In case of cross-db, syscurconfigs should also exist in dbo schema
SELECT * FROM db1.sys.SySCuRConFIgS ORDER BY config;
GO

SELECT * FROM db1.dbo.SySCuRConFIgS ORDER BY config;
GO

SELECT * FROM sys.sysconfigures ORDER BY config;
GO

-- sysconfigures should also exist in dbo schema
select * from dbo.SySConFIGuReS ORDER BY config;
go

-- In case of cross-db, sysconfigures should also exist in dbo schema
SELECT * FROM db1.sys.SySConFIGuReS ORDER BY config;
GO

SELECT * FROM db1.dbo.SySConFIGuReS ORDER BY config;
GO

SELECT * FROM sys.babelfish_configurations ORDER BY configuration_id;
GO

INSERT INTO sys.babelfish_configurations
     VALUES (1234,
             'testing',
             1,
             0,
             0,
             1,
             'asdf',
             sys.bitin('1'),
             sys.bitin('0'),
             'testing',
             'testing'
             );
GO

-- These below test cases are just to validate the schema rewrite from dbo to sys in different scenarios.
select (select count(*) from DbO.SySConFIGuReS) as x, (select count(*) from [DbO].SySCuRConFIgS) as y;
go

select count(*) from DbO.SySConFIGuReS x inner join [DbO].SySCuRConFIgS y on x.value=y.value;
go

DROP DATABASE DB1;
GO

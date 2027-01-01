-- WAITFOR DELAY and WAITFOR TIME wait, and a bad value is an error
DECLARE @t0 datetime2 = SYSDATETIME()
WAITFOR DELAY '00:00:01'
SELECT CASE WHEN DATEDIFF(millisecond, @t0, SYSDATETIME()) >= 900 THEN 'waited' ELSE 'too short' END
GO
DECLARE @t0 datetime2 = SYSDATETIME()
DECLARE @d varchar(12) = '00:00:00.500'
WAITFOR DELAY @d
SELECT CASE WHEN DATEDIFF(millisecond, @t0, SYSDATETIME()) >= 450 THEN 'waited' ELSE 'too short' END
GO
DECLARE @t0 datetime2 = SYSDATETIME()
DECLARE @until varchar(20) = CONVERT(varchar(20), DATEADD(second, 2, GETDATE()), 108)
WAITFOR TIME @until
SELECT CASE WHEN DATEDIFF(millisecond, @t0, SYSDATETIME()) >= 1000 THEN 'waited' ELSE 'too short' END
GO
-- in a procedure, in a loop
CREATE PROCEDURE wf_p AS
BEGIN
    DECLARE @i int = 0
    WHILE @i < 3
    BEGIN
        WAITFOR DELAY '00:00:00.100'
        SET @i += 1
    END
    SELECT @i
END
GO
EXEC wf_p
GO
DROP PROCEDURE wf_p
GO
WAITFOR DELAY 'not a time'
GO

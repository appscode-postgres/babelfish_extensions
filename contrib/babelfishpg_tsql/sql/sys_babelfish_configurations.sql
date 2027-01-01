-- The value and value_in_use is set to 1 because SSMS-Babelfish connectivity requires it.
INSERT INTO sys.babelfish_configurations
    VALUES (
            16387,
            'SMO and DMO XPs',
            1,
            0,
            1,
            1,
            'Enable or disable SMO and DMO XPs',
            sys.bitin('1'),
            sys.bitin('1'),
            'Enable or disable SMO and DMO XPs',
            'Enable or disable SMO and DMO XPs'
            ),
            (
            1534,
            'user options',
            0,
            0,
            32767,
            0,
            'user options',
            sys.bitin('1'),
            sys.bitin('0'),
            'user options',
            'user options'
            ),
            (
            115,
            'nested triggers',
            1,
            0,
            1,
            1,
            'Allow triggers to be invoked within triggers',
            sys.bitin('1'),
            sys.bitin('0'),
            'Allow triggers to be invoked within triggers',
            'Allow triggers to be invoked within triggers'
            ),
            (
            124,
            'default language',
            0,
            0,
            9999,
            0,
            'default language',
            sys.bitin('1'),
            sys.bitin('0'),
            'default language',
            'default language'
            ),
            (
            1126,               
            'default full-text language',
            1033,
            0,
            2147483647,
            1033,
            'default full-text language',
            sys.bitin('1'),
            sys.bitin('1'),
            'default full-text language',
            'default full-text language'
            ),

            (
            1127,
            'two digit year cutoff',
            2049,
            1753,
            9999,
            2049,
            'two digit year cutoff',
            sys.bitin('1'),
            sys.bitin('1'),
            'two digit year cutoff',
            'two digit year cutoff'
            ),
            (
            1555,
            'transform noise words',
            0,
            0,
            1,
            0,
            'Transform noise words for full-text query',
            sys.bitin('1'),
            sys.bitin('1'),
            'Transform noise words for full-text query',
            'Transform noise words for full-text query'
            );

-- Options that sp_configure can show and, where truthful, change
INSERT INTO sys.babelfish_configurations
    VALUES
            (518, 'show advanced options', 0, 0, 1, 0, 'show advanced options', sys.bitin('1'), sys.bitin('0'), 'show advanced options', 'show advanced options'),
            (1562, 'clr enabled', 0, 0, 1, 0, 'clr enabled', sys.bitin('1'), sys.bitin('0'), 'clr enabled', 'clr enabled'),
            (1587, 'clr strict security', 1, 0, 1, 1, 'clr strict security', sys.bitin('1'), sys.bitin('1'), 'clr strict security', 'clr strict security'),
            (1539, 'max degree of parallelism', 0, 0, 32767, 0, 'max degree of parallelism', sys.bitin('1'), sys.bitin('1'), 'max degree of parallelism', 'max degree of parallelism'),
            (1538, 'cost threshold for parallelism', 5, 0, 32767, 5, 'cost threshold for parallelism', sys.bitin('1'), sys.bitin('1'), 'cost threshold for parallelism', 'cost threshold for parallelism'),
            (1544, 'max server memory (MB)', 2147483647, 128, 2147483647, 2147483647, 'max server memory (MB)', sys.bitin('1'), sys.bitin('1'), 'max server memory (MB)', 'max server memory (MB)'),
            (1543, 'min server memory (MB)', 0, 0, 2147483647, 0, 'min server memory (MB)', sys.bitin('1'), sys.bitin('1'), 'min server memory (MB)', 'min server memory (MB)'),
            (1581, 'optimize for ad hoc workloads', 0, 0, 1, 0, 'optimize for ad hoc workloads', sys.bitin('1'), sys.bitin('1'), 'optimize for ad hoc workloads', 'optimize for ad hoc workloads'),
            (117, 'remote access', 1, 0, 1, 1, 'remote access', sys.bitin('0'), sys.bitin('0'), 'remote access', 'remote access'),
            (1576, 'remote admin connections', 0, 0, 1, 0, 'remote admin connections', sys.bitin('1'), sys.bitin('0'), 'remote admin connections', 'remote admin connections'),
            (16384, 'Agent XPs', 0, 0, 1, 0, 'Agent XPs', sys.bitin('1'), sys.bitin('1'), 'Agent XPs', 'Agent XPs'),
            (16388, 'Ole Automation Procedures', 0, 0, 1, 0, 'Ole Automation Procedures', sys.bitin('1'), sys.bitin('1'), 'Ole Automation Procedures', 'Ole Automation Procedures'),
            (16390, 'xp_cmdshell', 0, 0, 1, 0, 'xp_cmdshell', sys.bitin('1'), sys.bitin('1'), 'xp_cmdshell', 'xp_cmdshell'),
            (16391, 'Ad Hoc Distributed Queries', 0, 0, 1, 0, 'Ad Hoc Distributed Queries', sys.bitin('1'), sys.bitin('1'), 'Ad Hoc Distributed Queries', 'Ad Hoc Distributed Queries'),
            (16386, 'Database Mail XPs', 0, 0, 1, 0, 'Database Mail XPs', sys.bitin('1'), sys.bitin('1'), 'Database Mail XPs', 'Database Mail XPs'),
            (1579, 'backup compression default', 0, 0, 1, 0, 'backup compression default', sys.bitin('1'), sys.bitin('0'), 'backup compression default', 'backup compression default'),
            (109, 'fill factor (%)', 0, 0, 100, 0, 'fill factor (%)', sys.bitin('0'), sys.bitin('1'), 'fill factor (%)', 'fill factor (%)'),
            (16393, 'contained database authentication', 0, 0, 1, 0, 'contained database authentication', sys.bitin('1'), sys.bitin('0'), 'contained database authentication', 'contained database authentication'),
            (103, 'user connections', NULL, 0, 32767, NULL, 'user connections', sys.bitin('0'), sys.bitin('1'), 'user connections', 'user connections');

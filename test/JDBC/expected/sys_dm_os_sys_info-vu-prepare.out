CREATE VIEW sys_dm_os_sys_info_test_view
AS
  SELECT
    CASE WHEN cpu_ticks > 0 THEN 'true' ELSE 'false' END AS cpu_ticks,
    CASE
        WHEN ms_ticks IS NOT NULL THEN 'true' ELSE 'false'
    END AS ms_ticks, 
    CASE WHEN cpu_count > 0 THEN 'true' ELSE 'false' END AS cpu_count,
    CASE WHEN hyperthread_ratio > 0 THEN 'true' ELSE 'false' END AS hyperthread_ratio,
    CASE WHEN physical_memory_kb > 0 THEN 'true' ELSE 'false' END AS physical_memory_kb,
    virtual_memory_kb,
    CASE WHEN committed_kb > 0 THEN 'true' ELSE 'false' END AS committed_kb,
    CASE WHEN committed_target_kb > 0 THEN 'true' ELSE 'false' END AS committed_target_kb,
    CASE WHEN visible_target_kb > 0 THEN 'true' ELSE 'false' END AS visible_target_kb,
    stack_size_in_bytes,
    os_quantum,
    os_error_mode,
    os_priority_class,
    CASE WHEN max_workers_count > 0 THEN 'true' ELSE 'false' END AS max_workers_count,
    CASE WHEN scheduler_count > 0 THEN 'true' ELSE 'false' END AS scheduler_count,
    CASE WHEN scheduler_total_count > 0 THEN 'true' ELSE 'false' END AS scheduler_total_count,
    deadlock_monitor_serial_number,
    CASE
        WHEN sqlserver_start_time_ms_ticks IS NOT NULL THEN 'true' ELSE 'false'
    END AS sqlserver_start_time_ms_ticks,
    CASE
        WHEN sqlserver_start_time IS NOT NULL THEN 'true' ELSE 'false'
    END AS sqlserver_start_time,
    affinity_type,
    affinity_type_desc,
    CASE WHEN process_kernel_time_ms >= 0 THEN 'true' ELSE 'false' END AS process_kernel_time_ms,
    CASE WHEN process_user_time_ms >= 0 THEN 'true' ELSE 'false' END AS process_user_time_ms,
    time_source,
    time_source_desc,
    virtual_machine_type,
    virtual_machine_type_desc,
    softnuma_configuration,
    softnuma_configuration_desc,
    process_physical_affinity,
    sql_memory_model,
    sql_memory_model_desc,
    CASE WHEN socket_count > 0 THEN 'true' ELSE 'false' END AS socket_count,
    CASE WHEN cores_per_socket > 0 THEN 'true' ELSE 'false' END AS cores_per_socket,
    numa_node_count,
    CASE WHEN container_type >= 0 THEN 'true' ELSE 'false' END AS container_type,
    CASE WHEN container_type_desc IS NOT NULL THEN 'true' ELSE 'false' END AS container_type_desc
  FROM sys.dm_os_sys_info 
GO

CREATE PROC sys_dm_os_sys_info_test_proc
AS 
  SELECT
    CASE WHEN cpu_ticks > 0 THEN 'true' ELSE 'false' END AS cpu_ticks,
    CASE
        WHEN ms_ticks IS NOT NULL THEN 'true' ELSE 'false'
    END AS ms_ticks, 
    CASE WHEN cpu_count > 0 THEN 'true' ELSE 'false' END AS cpu_count,
    CASE WHEN hyperthread_ratio > 0 THEN 'true' ELSE 'false' END AS hyperthread_ratio,
    CASE WHEN physical_memory_kb > 0 THEN 'true' ELSE 'false' END AS physical_memory_kb,
    virtual_memory_kb,
    CASE WHEN committed_kb > 0 THEN 'true' ELSE 'false' END AS committed_kb,
    CASE WHEN committed_target_kb > 0 THEN 'true' ELSE 'false' END AS committed_target_kb,
    CASE WHEN visible_target_kb > 0 THEN 'true' ELSE 'false' END AS visible_target_kb,
    stack_size_in_bytes,
    os_quantum,
    os_error_mode,
    os_priority_class,
    CASE WHEN max_workers_count > 0 THEN 'true' ELSE 'false' END AS max_workers_count,
    CASE WHEN scheduler_count > 0 THEN 'true' ELSE 'false' END AS scheduler_count,
    CASE WHEN scheduler_total_count > 0 THEN 'true' ELSE 'false' END AS scheduler_total_count,
    deadlock_monitor_serial_number,
    CASE
        WHEN sqlserver_start_time_ms_ticks IS NOT NULL THEN 'true' ELSE 'false'
    END AS sqlserver_start_time_ms_ticks,
    CASE
        WHEN sqlserver_start_time IS NOT NULL THEN 'true' ELSE 'false'
    END AS sqlserver_start_time,
    affinity_type,
    affinity_type_desc,
    CASE WHEN process_kernel_time_ms >= 0 THEN 'true' ELSE 'false' END AS process_kernel_time_ms,
    CASE WHEN process_user_time_ms >= 0 THEN 'true' ELSE 'false' END AS process_user_time_ms,
    time_source,
    time_source_desc,
    virtual_machine_type,
    virtual_machine_type_desc,
    softnuma_configuration,
    softnuma_configuration_desc,
    process_physical_affinity,
    sql_memory_model,
    sql_memory_model_desc,
    CASE WHEN socket_count > 0 THEN 'true' ELSE 'false' END AS socket_count,
    CASE WHEN cores_per_socket > 0 THEN 'true' ELSE 'false' END AS cores_per_socket,
    numa_node_count,
    CASE WHEN container_type >= 0 THEN 'true' ELSE 'false' END AS container_type,
    CASE WHEN container_type_desc IS NOT NULL THEN 'true' ELSE 'false' END AS container_type_desc
  FROM sys.dm_os_sys_info 
GO

CREATE FUNCTION sys_dm_os_sys_info_test_func()
RETURNS INT
AS
BEGIN
    RETURN (SELECT COUNT(*) FROM sys.dm_os_sys_info)
END
GO

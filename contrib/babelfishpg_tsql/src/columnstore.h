/*-------------------------------------------------------------------------
 *
 * columnstore.h
 *	  Row storage emulation of SQL Server columnstore indexes.
 *
 *-------------------------------------------------------------------------
 */
#ifndef BBF_COLUMNSTORE_H
#define BBF_COLUMNSTORE_H

#include "nodes/parsenodes.h"

/* request made by the T-SQL grammar, never stored in the catalogs */
#define BBF_COLUMNSTORE_REQUEST			"bbf_columnstore_request"
#define BBF_COLUMNSTORE_DROP_EXISTING	"bbf_columnstore_drop_existing"
/* reloption of an emulated index: "clustered" or "nonclustered" */
#define BBF_COLUMNSTORE_RELOPTION		"bbf_columnstore"

extern bool bbf_is_columnstore_request(IndexStmt *stmt);
extern void bbf_prepare_columnstore_index(IndexStmt *stmt);
extern Oid bbf_find_existing_index(IndexStmt *stmt, Oid relid, bool columnstore);
extern List *bbf_extract_inline_indexes(CreateStmt *stmt);
extern bool bbf_table_has_columnstore_index(Oid relid);
extern bool bbf_is_columnstore_index(Oid indexid);

#endif							/* BBF_COLUMNSTORE_H */

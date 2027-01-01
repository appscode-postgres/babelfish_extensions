/*-------------------------------------------------------------------------
 *
 * update_set.h
 *	  Variables in the SET clause of an UPDATE, see update_set.c
 *
 *-------------------------------------------------------------------------
 */
#ifndef UPDATE_SET_H
#define UPDATE_SET_H

#include "nodes/parsenodes.h"
#include "utils/relcache.h"

extern Oid	bbf_sys_func(const char *name, int nargs, const Oid *argtypes, Oid *cache);
extern Oid	bbf_assign_var_oid(void);
extern List *bbf_take_assignments(List **targets);
extern void bbf_fold_assignments(ReturningClause *returning, Relation target);
extern void bbf_update_set_values(Query *query);

#endif							/* UPDATE_SET_H */

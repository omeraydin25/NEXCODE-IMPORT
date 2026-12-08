---
stage: Data Access
group: Database Frameworks
info: Any user with at least the Maintainer role can merge updates to this content. For details, see <https://docs.gitlab.com/development/development_processes/#development-guidelines-review>.
title: Avoid rescuing database exceptions
---

Avoid rescuing the following exceptions as part of a standard query path.
GitLab enforces this guidance with RuboCop:

- `ActiveRecord::QueryCanceled` (`Database/RescueQueryCanceled`)
- `ActiveRecord::StatementTimeout` (`Database/RescueStatementTimeout`)

A fallback that runs after a canceled or timed-out query can hide an expensive query.
When the query reaches its time limit, that time has already elapsed before the fallback starts.

If a database error occurs inside a PostgreSQL transaction, rescuing the Ruby exception can leave the transaction unable to run further statements.
Let the exception leave the affected transaction block so Active Record rolls back.
For more information, see [exception handling and rolling back in Active Record transactions](https://api.rubyonrails.org/classes/ActiveRecord/Transactions/ClassMethods.html#module-ActiveRecord::Transactions::ClassMethods-label-Exception+handling+and+rolling+back).

Review the [query performance guidelines](query_performance.md) and reduce the cost of the query.
If the operation can process records in smaller groups, use `each_batch` to [iterate over records in batches](iterating_tables_in_batches.md).
Reserve a rescue for rare cases or a temporary patch while you fix the underlying query.

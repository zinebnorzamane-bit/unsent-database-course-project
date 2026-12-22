# Unsent Database

MySQL database implementation for the Unsent course project. The schema models user accounts, private drafts, publications, tags, content reports, and moderation actions.

## Requirements

- MySQL 8.0.16 or later

## Files

- `unsent_mysql.sql` creates the schema, database objects, and synthetic sample data.
- `Unsent_Evidence_Queries.sql` contains read-only queries for checking the schema and views.

## Setup

Run `unsent_mysql.sql` in a dedicated course or test environment. The script drops and recreates the `unsent_db` database before creating its objects. Run the queries in `Unsent_Evidence_Queries.sql` after setup to inspect the results.

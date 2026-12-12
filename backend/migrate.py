"""Create the FastAPI ORM schema on a new, empty Supabase public schema."""

import models  # noqa: F401 - registers ORM tables with Base.metadata
from sqlalchemy import inspect

from database import Base, engine


def main() -> None:
    expected_tables = set(Base.metadata.tables)

    with engine.begin() as connection:
        connection.exec_driver_sql("SET LOCAL search_path TO public")
        existing_tables = set(inspect(connection).get_table_names(schema="public"))
        conflicts = sorted(expected_tables & existing_tables)
        if conflicts:
            names = ", ".join(conflicts)
            raise RuntimeError(
                "Schema bootstrap stopped because application tables already exist "
                f"in public: {names}. Inspect the existing schema; this command "
                "only supports a new, empty application schema."
            )

        Base.metadata.create_all(bind=connection)

    print(f"Created {len(expected_tables)} application tables in public.")


if __name__ == "__main__":
    main()

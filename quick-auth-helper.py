#!/usr/bin/env python3
"""Quick-Auth helper: create Superset role with Gamma's permissions."""
import os
import sys

from flask_appbuilder.security.sqla import models as fab_models
from superset import db
from superset.app import create_app

role_name = os.environ.get("TARGET_ROLE", "")
if not role_name:
    print("ERROR:TARGET_ROLE not set")
    sys.exit(1)

app = create_app()
with app.app_context():
    existing = db.session.query(fab_models.Role).filter_by(name=role_name).first()
    if existing:
        print("EXISTS:%d" % existing.id)
        sys.exit(0)

    gamma = db.session.query(fab_models.Role).filter_by(name="Gamma").first()
    if gamma:
        nr = fab_models.Role(name=role_name)
        nr.permissions = gamma.permissions
        db.session.add(nr)
        db.session.commit()
        print("CREATED:%d" % nr.id)
    else:
        print("ERROR:Gamma not found")
        sys.exit(1)

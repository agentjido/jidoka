# Script for populating the database. You can run it as:
#
#     mix run priv/repo/seeds.exs
#
:ok = Jidoka.Accounts.DevelopmentSeed.load()
:ok = Jidoka.Actors.Seeds.load()

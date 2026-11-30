defmodule AshJourneys.ProcessStepsTest.J51217 do
  use AshJourneys.Journeys,
    surfaces: AshJourneys.Test.Surfaces,
    personas: AshJourneys.Test.Personas,
    world: AshJourneys.Test.World,
    processes: AshJourneys.Test.Processes

journey :sample do
version 1
kind :how_to
title "A sample"
goal "It is done."
outcome "It is done."
locales [:en]
persona :admin, :tenant_admin
persona :leaver, :member
world bind: [leaver: {:user, :leaver}]

step :wait, as: :admin do
  open :home
  say "Wait for the review."
  expect task: {"accounts.close", "Review", :waiting}, subject: :leaver
end

end

end

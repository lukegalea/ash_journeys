# Tests tagged :cucumber_js read exports with the reference Cucumber tools, which need
# node and `npm ci --prefix test/cucumber_js`. CI always runs them.
cucumber_js? =
  System.find_executable("node") != nil and
    File.dir?(Path.expand("cucumber_js/node_modules/@cucumber/gherkin", __DIR__))

if System.get_env("CI") && !cucumber_js?,
  do:
    raise("CI must run the :cucumber_js tests: install node and npm ci --prefix test/cucumber_js")

ScopedEnv.Test.start!()

ExUnit.start(exclude: if(cucumber_js?, do: [], else: [:cucumber_js]))

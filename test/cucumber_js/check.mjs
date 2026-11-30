// Reads a stream exported by `mix ash_journeys.export.messages` with the reference
// Cucumber tools and prints, as JSON, what each of them made of it:
//   node check.mjs <stream.ndjson>
import fs from 'node:fs'
import { AstBuilder, GherkinClassicTokenMatcher, Parser, compile } from '@cucumber/gherkin'
import { IdGenerator } from '@cucumber/messages'
import { Query } from '@cucumber/query'
import { JUnitXmlPrinter } from '@cucumber/junit-xml-formatter'

const envelopes = fs
  .readFileSync(process.argv[2], 'utf8')
  .split('\n')
  .filter(Boolean)
  .map((line) => JSON.parse(line))

// Ids are the exporter's own; everything else must be what the parser builds.
const withoutIds = (value) =>
  Array.isArray(value)
    ? value.map(withoutIds)
    : value && typeof value === 'object'
      ? Object.fromEntries(
          Object.entries(value)
            .filter(([key]) => key !== 'id' && key !== 'astNodeIds' && key !== 'astNodeId')
            .map(([key, v]) => [key, withoutIds(v)])
        )
      : value

const same = (a, b) => JSON.stringify(a) === JSON.stringify(b)
const sorted = (value) =>
  Array.isArray(value)
    ? value.map(sorted)
    : value && typeof value === 'object'
      ? Object.fromEntries(Object.keys(value).sort().map((k) => [k, sorted(value[k])]))
      : value

const documents = Object.fromEntries(
  envelopes.filter((e) => e.gherkinDocument).map((e) => [e.gherkinDocument.uri, e.gherkinDocument])
)
const pickles = envelopes.filter((e) => e.pickle).map((e) => e.pickle)

const sources = envelopes
  .filter((e) => e.source)
  .map(({ source }) => {
    const report = { uri: source.uri }
    try {
      const parser = new Parser(new AstBuilder(IdGenerator.incrementing()), new GherkinClassicTokenMatcher())
      const parsed = { ...parser.parse(source.data), uri: source.uri }
      report.parsed = true
      report.document = same(sorted(withoutIds(parsed)), sorted(withoutIds(documents[source.uri])))
      const compiled = compile(parsed, source.uri, IdGenerator.incrementing())
      const emitted = pickles.filter((p) => p.uri === source.uri)
      // The run's locale is the pickle's language; the source's dialect is Gherkin's English.
      const comparable = (p) => sorted(withoutIds({ ...p, language: undefined }))
      report.pickles =
        compiled.length === emitted.length &&
        compiled.every((p, i) => same(comparable(p), comparable(emitted[i])))
    } catch (error) {
      report.parsed = false
      report.error = error.message.split('\n').slice(0, 2).join(' | ')
    }
    return report
  })

const query = new Query()
for (const envelope of envelopes) query.update(envelope)

const lineage = pickles.map((pickle) => {
  const found = query.findLineageBy(pickle)
  return { pickle: pickle.id, scenario: found?.scenario?.id ?? null }
})

let xml = ''
let junit
try {
  const printer = new JUnitXmlPrinter({}, (chunk) => (xml += chunk))
  for (const envelope of envelopes) printer.update(envelope)
  const suite = xml.match(/<testsuite [^>]*>/)[0]
  const attr = (name) => Number(suite.match(new RegExp(`${name}="(\\d+)"`))[1])
  const cases = xml.split('<testcase ').slice(1).map((chunk) => {
    const body = chunk.split('</testcase>')[0]
    return {
      name: chunk.match(/ name="([^"]*)"/)[1],
      verdict: /<failure[\s/>]/.test(body) ? 'failure' : /<skipped[\s/>]/.test(body) ? 'skipped' : 'pass'
    }
  })
  junit = { tests: attr('tests'), failures: attr('failures'), skipped: attr('skipped'), cases }
} catch (error) {
  junit = { error: error.message }
}

console.log(JSON.stringify({ sources, lineage, junit }))

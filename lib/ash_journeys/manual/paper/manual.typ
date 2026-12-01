// A manual: its title, a contents list, then one section per journey: the journey's title as an
// outlined heading, its goal, its steps as an exact table (number, who, what to do) with each
// step's figures in a full-width row under it, and the line naming the run that proves it. Every
// string arrives in the payload; none is written here.
#import "paper.typ": *
#import "paper-exact.typ": paper-runs
#import "paper-sections.typ": paper-section-heading, paper-outline
#import "paper-figures.typ": paper-section-figure

// The kernel's paper-section-table over a section's steps (every cell marked, styled by the theme,
// a row never split across a page), with one more row after each step that has figures: a single
// cell across the table holding the figures keyed "<step number>-…", in payload order.
#let steps-table(s) = {
  let table-key = s.key + "/steps"
  let columns = s.columns.at("steps")
  let figures = s.at("figures", default: ())
  let t = paper-theme
  let style = (:)
  if "table_stroke" in t { style.insert("stroke", 0.5pt + rgb(t.table_stroke)) }
  if "table_header_fill" in t { style.insert("fill", (x, y) => if y == 0 { rgb(t.table_header_fill) }) }
  let head = if "table_header_text" in t {
    c => text(fill: rgb(t.table_header_text), strong(s.labels.at("steps." + c)))
  } else { c => strong(s.labels.at("steps." + c)) }
  paper-mark("table", table-key, "start")
  table(
    columns: columns.len(),
    ..style,
    table.header(..columns.map(head)),
    ..s.tables.at("steps").enumerate().map(((i, row)) => {
      let cells = columns.enumerate().map(((j, c)) => {
        let key = table-key + "/" + str(i) + "/" + c
        table.cell(breakable: false, {
          if j == 0 { paper-mark("row", table-key + "/" + str(i), "start") }
          paper-mark("cell", key, "start")
          paper-runs(row.at(c))
          paper-mark("cell", key, "end")
        })
      })
      let shown = figures.filter(f => f.key.starts-with(str(i + 1) + "-"))
      if shown.len() == 0 { cells } else {
        cells + (table.cell(colspan: columns.len(), breakable: false, {
          for f in shown { paper-section-figure(s, f.key) }
        }),)
      }
    }).flatten(),
  )
  paper-mark("table", table-key, "end")
}

#show: paper-setup
#paper-title()
#paper-outline()
#for s in paper-data.sections {
  paper-section-heading(s)
  paper-block("field", s.key + "/goal", s.fields.at("goal"))
  steps-table(s)
  paper-block("field", s.key + "/proof", emph(s.fields.at("proof")))
}
#paper-finish()

// A manual: its title, a contents list, then one section per journey: the journey's title as an
// outlined heading, its goal, its steps as an exact table (number, who, what to do), and the line
// naming the run that proves it. Every string arrives in the payload; none is written here.
#import "paper.typ": *
#import "paper-sections.typ": paper-section-heading, paper-section-table, paper-outline
#show: paper-setup
#paper-title()
#paper-outline()
#for s in paper-data.sections {
  paper-section-heading(s)
  paper-block("field", s.key + "/goal", s.fields.at("goal"))
  paper-section-table(s, "steps")
  paper-block("field", s.key + "/proof", emph(s.fields.at("proof")))
}
#paper-finish()

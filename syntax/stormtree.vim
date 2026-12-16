" Storm's syntax tree (:Storm debug tree)
if exists('b:current_syntax')
  finish
endif

syn match stormtreeLength /^\s*\zs\d\+\ze ->/
syn match stormtreeArrow /->/
syn match stormtreeKey /\<\(production\|indent\):/
syn match stormtreeProduction /@ \d\+ of \S\+/ contains=stormtreeIndex,stormtreeRule
syn match stormtreeIndex /\d\+/ contained
syn match stormtreeRule /of \zs\S\+/ contained
syn match stormtreeIndent /\[\d\+-\d\+\][+?]\?/
syn region stormtreeText matchgroup=stormtreeQuote start=/\(-> \)\@<='/ end=/'\ze\( (matches\|$\| #\)/ oneline contains=stormtreeEscape
syn match stormtreeEscape /\\./ contained
syn region stormtreeRegex matchgroup=stormtreeMatches start=/(matches "/ end=/")/ oneline skip=/\\./
syn match stormtreeColor /#\w\+/
syn match stormtreeDelimiter /(delimiter)/

hi def link stormtreeLength Number
hi def link stormtreeArrow Operator
hi def link stormtreeKey Keyword
hi def link stormtreeIndex Comment
hi def link stormtreeRule Type
hi def link stormtreeIndent Number
hi def link stormtreeQuote String
hi def link stormtreeText String
hi def link stormtreeEscape SpecialChar
hi def link stormtreeMatches Comment
hi def link stormtreeRegex Special
hi def link stormtreeColor Identifier
hi def link stormtreeDelimiter Comment

let b:current_syntax = 'stormtree'

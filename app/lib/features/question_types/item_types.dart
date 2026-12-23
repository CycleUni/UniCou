/// The question types this App can show (SDD §22.53.4).
library;

/// Sent on every request as `X-UniCou-Item-Types`, so the server knows not to hand us something we cannot show.
const itemTypesHeaderName = 'X-UniCou-Item-Types';
const newItemTypes = 'hotspot,numeric,ordering';

/// Anything else was added after this App was built: it asks to be updated instead of showing a text box.
const knownItemTypes = {'single', 'multi', 'text', 'image', 'hotspot', 'numeric', 'ordering'};

/// Activity kinds this App can show; another one asks to be updated too (SDD §22.79).
const knownActivityKinds = {'question', 'quick', 'set', 'peer', 'exam'};

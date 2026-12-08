var FACE = {
  name: 'Orrery',
  blurb: 'The solar system today, from above the Sun. The planets are where they are in their orbits, and the months around the edge are where the Earth will be on the first of each.',
  defaults: {Theme: 0, Opt1: 1, Opt2: 1, Opt3: 1},
  options: [
    {section: 'Orrery'},
    {key: 'Theme', label: 'Look', type: 'select', options: [[0, 'Deep space'], [1, 'Blueprint']]},
    {key: 'Opt1', label: 'The outer planets', type: 'toggle', note: 'Off, Mercury to Mars fill the face.'},
    {key: 'Opt2', label: 'The Moon around the Earth', type: 'toggle'},
    {key: 'Opt3', label: 'Next equinox or solstice', type: 'toggle', note: 'Shown when the weather is off.'}
  ]
};

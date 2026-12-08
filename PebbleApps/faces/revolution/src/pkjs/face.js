var FACE = {
  name: 'Révolution',
  blurb: 'Time as the French Republic kept it from 1793: ten hours a day, a hundred minutes an hour, and a year that begins on the day of the autumn equinox in Paris.',
  defaults: {Theme: 0, Opt1: 1},
  options: [
    {section: 'Révolution'},
    {key: 'Theme', label: 'Look', type: 'select', options: [[0, 'Day'], [1, 'Night']]},
    {key: 'Opt1', label: 'Ordinary time too', type: 'toggle'}
  ]
};

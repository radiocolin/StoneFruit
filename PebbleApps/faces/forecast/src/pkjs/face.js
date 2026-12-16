var FACE = {
  name: 'Forecast',
  defaults: {Theme: 0, Opt1: 0, Opt2: 1, ShowWeather: 1},
  health: true,
  options: [
    {section: 'Forecast'},
    {key: 'Theme', label: 'Dial', type: 'select', options: [[0, 'Dark'], [1, 'Light']]},
    {key: 'Opt1', label: 'The time in figures', type: 'toggle'},
    {key: 'Opt2', label: 'When it will rain', type: 'toggle'}
  ]
};

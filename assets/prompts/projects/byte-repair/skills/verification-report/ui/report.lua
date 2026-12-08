-- "view" switches between the results and the coverage; "open" shows or
-- hides one function's details. A field set to nil is dropped, which is how
-- the layout's `if` reads false.
function update(data, event)
  if event.name == "view" then
    data.show_results = event.value == "results" or nil
    data.show_coverage = event.value == "coverage" or nil
  elseif event.name == "open" then
    for _, fn in ipairs(data.functions) do
      if fn.name == event.value then
        fn.open = not fn.open or nil
        fn.closed = not fn.open or nil
        fn.toggle = fn.open and "Hide details" or "Details"
      end
    end
  end
  return data
end

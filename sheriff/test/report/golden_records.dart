// The golden SHERIFF/1 lines (spec §4.2). record_test.dart checks that sheriff
// prints them, and record_schema_test.dart that they validate against
// doc/schema/record-1.schema.json.
library;

/// A passing property's record.
const goldenPassedRecord =
    'SHERIFF/1 {"schema":1,"property":"holds","kind":"property",'
    '"status":"passed","verdict":"tested","wording":"held on 33,684 random '
    'cases (seed 4f2a9c11). With 95% confidence, fewer than 0.0089% of '
    'generated inputs break it.","evidence":{"cases":33684,"invalid":12,'
    '"seed":"4f2a9c11","platform":"vm","exhaustive":null},"failure":null,'
    '"statistics":{"collect":{},"classify":{},"cover":[]},"healthCheck":null}';

/// A failing property's record, with a counterexample.
const goldenFailedRecord =
    'SHERIFF/1 {"schema":1,"property":"reverse twice is identity",'
    '"kind":"property","status":"failed","verdict":null,"wording":null,'
    '"evidence":{"cases":36,"invalid":0,"seed":"4f2a9c11","platform":"js",'
    '"exhaustive":null},"failure":{"error":"Expected: <= 5 Actual: 6",'
    '"errorType":"String","counterexample":[{"label":"xs","value":"[0, -1]"}],'
    '"steps":null,"stepFailure":null,"notes":[],"casesBeforeFailure":37,"shrinks":112,'
    '"reproduce":"sheriff1:AAEC"},"statistics":{"collect":{},"classify":{},'
    '"cover":[]},"healthCheck":null}';

/// A failing stateful property's record: steps, no counterexample.
const goldenStatefulFailedRecord =
    'SHERIFF/1 {"schema":1,"property":"counter matches its model",'
    '"kind":"stateful","status":"failed","verdict":null,"wording":null,'
    '"evidence":{"cases":11,"invalid":0,"seed":"4f2a9c11","platform":"vm",'
    '"exhaustive":null},"failure":{"error":"Expected: <0> Actual: <10>",'
    '"errorType":"String","counterexample":[],'
    '"steps":["increment(by: 10)","reset()"],'
    '"stepFailure":"invariant \'value matches model\' failed after step 2",'
    '"notes":[],"casesBeforeFailure":12,"shrinks":40,'
    '"reproduce":"sheriff1:AAEC"},'
    '"statistics":{"collect":{},"classify":{},"cover":[]},"healthCheck":null}';

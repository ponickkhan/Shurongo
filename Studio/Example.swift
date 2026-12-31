let exampleFeature="Add two independent cursor movement helpers, then verify their combined output with an integration test."
let sampleSteps=[
    WorkSpec(id:1,prompt:"Add a horizontal cursor helper",files:["colorama/move_x.py"],reads:["colorama/ansi.py"],criteria:"Positive offsets move right.",contract:"move_x(steps) returns an ANSI sequence."),
    WorkSpec(id:2,prompt:"Add a vertical cursor helper",files:["colorama/move_y.py"],reads:["colorama/ansi.py"],criteria:"Positive offsets move down.",contract:"move_y(steps) returns an ANSI sequence."),
    WorkSpec(id:3,prompt:"Verify diagonal movement",files:["colorama/tests/movement_test.py"],reads:["colorama/move_x.py","colorama/move_y.py"],needs:[1,2],criteria:"Test exact output for both helpers.",contract:"A self-contained unittest suite.")
]

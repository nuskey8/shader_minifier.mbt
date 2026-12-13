///|
test "GLSL source, directives and token boundaries" {
  assert_eq(
    @shader_minifier.minify(
      "#version 300 es\n// test\nvoid main() { gl_FragColor = vec4(0.2, 0.4, 0.6, 0.); }",
    ),
    "#version 300 es\nvoid main(){gl_FragColor=vec4(.2,.4,.6,0);}",
  )
  assert_eq(
    @shader_minifier.minify("void main(){ x = a + +b; y = a - -b; }"),
    "void main(){x=a+b;y=a+b;}",
  )
  assert_eq(
    @shader_minifier.minify(
      "#define A(x) ((x)+1)\nvoid main(){ /* a */ x=A(2); }",
    ),
    "#define A(x)((x)+1)\nvoid main(){x=A(2);}",
  )
}

///|
/// Shader Minifier tests/unit/externals.frag and externals.expected
test "name model and exported names" {
  let src =
    #|uniform int i, n, e;
    #|int f() { int var1, var2, var3, var4, var5; return i; }
    #|int g() { int var1, var2, var3, var4, var5; return n; }
    #|int h() { int var1, var2, var3, var4, var5; return e; }
  let defaults : @shader_minifier.Options = Default::default()
  let result = @shader_minifier.minify_with_map(src, options={
    ..defaults,
    no_remove_unused: true,
  })
  assert_eq(
    result.code,
    "uniform int i,n,r;int t(){return i;}int u(){return n;}int e(){return r;}",
  )
  assert_eq(result.externals["e"], "r")
  assert_eq(
    @shader_minifier.minify(src, options={
      ..defaults,
      no_remove_unused: true,
      preserve_externals: true,
    }),
    "uniform int i,n,e;int r(){return i;}int t(){return n;}int u(){return e;}",
  )
}

///|
test "rewrite, preserve types and discard unreachable functions" {
  let defaults : @shader_minifier.Options = Default::default()
  let opt = { ..defaults, no_renaming: true, }
  assert_eq(
    @shader_minifier.minify(
      "float unused(){return 0.;} void main(){float a=2.0*3.0; gl_FragColor=vec4(a);}",
      options=opt,
    ),
    "void main(){gl_FragColor=vec4(6);}",
  )
  assert_eq(
    @shader_minifier.minify(
      "void main(){x=vec2(v.r,v.g);y=vec3(.2,.2,.2);z=vec4(v.r,v.g,w.s,w.t);}",
      options=opt,
    ),
    "void main(){x=vec2(v);y=vec3(.2);z=vec4(v.xy,w);}",
  )
  assert_eq(
    @shader_minifier.minify(
      "void main(){if(a){x=x+1;y++;}return;z++;}",
      options=opt,
    ),
    "void main(){if(a)x+=1,y++;return;}",
  )
  assert_true(
    @shader_minifier.minify(
      "int add(int first,int second){return first+second;}void main(){x=add(1,2);}",
      options={ ..defaults, no_inlining: true, },
    ).has_prefix("int "),
  )
}

///|
test "invalid input raises ParseError" {
  for
    src in [
      "void main(}", "/*", "void main(){", "x=2e+;", "#if 0\ninvalid return type\n#endif\nvoid main(){}",
    ] {
    try @shader_minifier.minify(src) catch {
      @shader_minifier.ParseError(_) => ()
    } noraise {
      _ => fail("expected ParseError")
    }
  }
}

///|
test "forward declarations and typed function inlining" {
  let defaults : @shader_minifier.Options = Default::default()
  let src = "float square(float x);void main(){color=vec4(square(.5));}float square(float x){return x*x;}"
  assert_eq(@shader_minifier.minify(src), "void main(){color=vec4(.25);}")
  assert_eq(
    @shader_minifier.minify(src, options={
      ..defaults,
      no_renaming: true,
      no_inlining: true,
    }),
    "float square(float x){return x*x;}void main(){color=vec4(square(.5));}",
  )
}

///|
test "preserve side effects and variable bindings" {
  let defaults : @shader_minifier.Options = Default::default()
  let options = { ..defaults, no_renaming: true, }
  assert_eq(
    @shader_minifier.minify(
      "void main(){vec2 v=vec2(1.);x=vec4(v,v);y=vec2(f(),f());}",
      options~,
    ),
    "void main(){vec2 v=vec2(1);x=vec4(v,v);y=vec2(f(),f());}",
  )
  assert_eq(
    @shader_minifier.minify("void main(){float a=0.;a++;x=a;}", options~),
    "void main(){float a=0.;a++;x=a;}",
  )
  assert_eq(
    @shader_minifier.minify("void main(){if(x){a();b();}}", options={
      ..options,
      no_sequence: true,
    }),
    "void main(){if(x){a();b();}}",
  )
}

///|
test "output parameters and vector writes remain assignable" {
  let defaults : @shader_minifier.Options = Default::default()
  let options = { ..defaults, no_renaming: true, }
  assert_eq(
    @shader_minifier.minify(
      "void setValue(out float x){x=3.;}void main(){float a=1.;setValue(a);}",
      options~,
    ),
    "void setValue(out float x){x=3.;}void main(){float a;setValue(a);}",
  )
  assert_eq(
    @shader_minifier.minify(
      "uniform vec3 P;void main(){vec3 a=P*2.;a.x=3.;gl_FragColor=vec4(a,1);}",
      options~,
    ),
    "uniform vec3 P;void main(){vec3 a=P*2.;a.x=3.;gl_FragColor=vec4(a,1);}",
  )
  assert_eq(
    @shader_minifier.minify("void main(){if(false){a();}else{b();}}", options~),
    "void main(){b();}",
  )
}

///|
test "preprocessor evaluates arithmetic, expands nested macros and retains unknown branches" {
  let defaults : @shader_minifier.Options = Default::default()
  let options = {
    ..defaults,
    no_inlining: true,
    preprocess: true,
    defines: ["FLAG", "N=3"],
    no_renaming: true,
  }
  let src =
    #|#define SQUARE(x) ((x)*(x))
    #|#if defined(FLAG) && (N << 1) == 6
    #|int value = SQUARE(N + 1);
    #|#elif 1
    #|removed
    #|#endif
  assert_eq(@shader_minifier.minify(src, options~), "int value=16;")
  assert_eq(
    @shader_minifier.minify(
      "#if 0\na\n#elif GL_ES\nint x;\n#else\nint y;\n#endif",
      options~,
    ),
    "#if GL_ES\nint x;\n#else\nint y;\n#endif\n",
  )
  for
    invalid in [
      "#if 1", "#else", "#define F(a,b) a\nF(1)", "#if 1\n#else\n#else\n#endif",
    ] {
    try @shader_minifier.minify(invalid, options~) catch {
      @shader_minifier.ParseError(_) => ()
    } noraise {
      _ => fail("invalid preprocessor input accepted")
    }
  }
}

///|
test "constant ternaries retain comma groups and discard effects only in the dead arm" {
  let defaults : @shader_minifier.Options = Default::default()
  let options = { ..defaults, no_remove_unused: true, no_renaming: true, }
  assert_eq(
    @shader_minifier.minify(
      "void main(){float a=1.,b=2.,c=3.;float r=false?a:true?b,c:a;o=vec4(r);}",
      options~,
    ),
    "void main(){o=vec4((2.,3.));}",
  )
  assert_eq(
    @shader_minifier.minify(
      "bool f(bool a,bool b,bool c){return (a?b:c)?true:false;}",
      options~,
    ),
    "bool f(bool a,bool b,bool c){return(a?b:c)?true:false;}",
  )
  assert_eq(
    @shader_minifier.minify(
      "void main(){if(x){if(y){a();}}else{b();}}",
      options~,
    ),
    "void main(){if(x){if(y)a();}else b();}",
  )
}

///|
test "global initializers do not invalidate function positions" {
  let defaults : @shader_minifier.Options = Default::default()
  let options = { ..defaults, no_renaming: true, no_inlining: true, }
  assert_eq(
    @shader_minifier.minify(
      "float g=2.*3.;float unused(){return g;}void main(){o=g;}",
      options~,
    ),
    "float g=6.;void main(){o=g;}",
  )
}

///|
test "overload reuse and HLSL semantics" {
  let defaults : @shader_minifier.Options = Default::default()
  let src = "uniform vec3 params[42];vec3 i_getFoo(){return params[4];}vec3 f1(){return i_getFoo();}vec3 f2(float a){return i_getFoo()+a;}"
  let code = @shader_minifier.minify(src, options={
    ..defaults,
    no_remove_unused: true,
  })
  assert_eq(
    code, "uniform vec3 v[42];vec3 e(){return v[4];}vec3 e(float e){return v[4]+e;}",
  )
  assert_true(
    code !=
    @shader_minifier.minify(src, options={
      ..defaults,
      no_remove_unused: true,
      no_overloading: true,
    }),
  )
  assert_eq(
    @shader_minifier.minify(
      "static const float2 p[1]={{0.,1.,},};float4 VS(uint id:SV_VertexID):SV_POSITION{return float4(p[id],0.,1.);}",
      options={ ..defaults, hlsl: true, no_renaming: true, },
    ),
    "static const float2 p[1]={{0.,1.}};float4 VS(uint id:SV_VertexID):SV_POSITION{return float4(p[id],0.,1.);}",
  )
}

///|
test "shadowing and global constants" {
  let defaults : @shader_minifier.Options = Default::default()
  let options = { ..defaults, no_remove_unused: true, no_renaming: true, }
  assert_eq(
    @shader_minifier.minify(
      "uniform int s;void main(){int x=0,y=5;switch(s){case 0:int y=s;y++;x=y;}o=vec4(x,y,0,1);}",
      options~,
    ),
    "uniform int s;void main(){int x=0;switch(s){case 0:int y=s;y++;x=y;}o=vec4(x,5,0,1);}",
  )
  assert_eq(
    @shader_minifier.minify(
      "const float k=1.;float f(float k){return k;}float g(){return f(k)+f(5.);}",
      options~,
    ),
    "float f(float k){return k;}float g(){return f(1.)+f(5.);}",
  )
}

///|
test "pre-expand repeated macro arguments" {
  let defaults : @shader_minifier.Options = Default::default()
  assert_eq(
    @shader_minifier.minify(
      "#define ADD(a,b) ((a)+(b))\nint n=ADD(ADD(1,2),3);",
      options={
        ..defaults,
        no_inlining: true,
        preprocess: true,
        no_renaming: true,
      },
    ),
    "int n=6;",
  )
}

///|
test "reuse HLSL parameter storage" {
  let defaults : @shader_minifier.Options = Default::default()
  let options = {
    ..defaults,
    hlsl: true,
    no_renaming: true,
    no_remove_unused: true,
    no_inlining: true,
  }
  assert_eq(
    @shader_minifier.minify(
      "float2x2 rot(float a){float s=sin(a),c=cos(a);return float2x2(c,-s,s,c);}",
      options~,
    ),
    "float2x2 rot(float a){float s=sin(a);a=cos(a);return float2x2(a,-s,s,a);}",
  )
}

///|
test "shared names across shader stages" {
  let src = "#version 460\nuniform Uniform1 { vec4 field; };"
  let result = @shader_minifier.minify_many([src, src])
  assert_eq(result.externals["field"], "U")
  assert_eq(result.code.length(), 2)
  assert_eq(result.code[0], "#version 460\nuniform Uniform1{vec4 U;};")
  assert_eq(result.code[1], result.code[0])
}

///|
test "structure field and swizzle use different namespaces" {
  let defaults : @shader_minifier.Options = Default::default()
  let source = "struct S{float r;};void main(){S a=S(1.);o=vec4(a.r,v.bgr);}"
  assert_eq(
    @shader_minifier.minify(source, options={ ..defaults, no_renaming: true, }),
    "struct S{float r;};void main(){S a=S(1.);o=vec4(a.r,v.zyx);}",
  )
}

///|
test "resolve declaration sizes and simplify only live branches" {
  let defaults : @shader_minifier.Options = Default::default()
  let options = { ..defaults, no_renaming: true, }
  assert_eq(
    @shader_minifier.minify(
      "const int N=2+3;uniform float u[N];void main(){if(0)x=f();else x=u[1];}",
      options~,
    ),
    "uniform float u[5];void main(){x=u[1];}",
  )
  assert_eq(
    @shader_minifier.minify("void main(){x=-.08/.8;y=4.3+3.4;}", options~),
    "void main(){x=-.1;y=7.7;}",
  )
}

///|
test "function prototypes are sorted by dependencies" {
  let defaults : @shader_minifier.Options = Default::default()
  let options = { ..defaults, no_renaming: true, no_inlining: true, }
  assert_eq(
    @shader_minifier.minify(
      "float f(float a);void main(){x=f(y);}float f(float a){return a*a;}",
      options~,
    ),
    "float f(float a){return a*a;}void main(){x=f(y);}",
  )
  try
    @shader_minifier.minify(
      "void f();void main(){f();}void f(){f();}",
      options~,
    )
  catch {
    @shader_minifier.ParseError(_) => ()
  } noraise {
    _ => fail("cyclic forward declarations accepted")
  }
}

///|
test "interface block members share external naming rules" {
  let source = "layout(std430,binding=0)buffer Data{float samples[];};void main(){samples[0]=1.;}"
  let result = @shader_minifier.minify_with_map(source)
  assert_eq(result.externals["samples"], "D")
  assert_eq(
    result.code,
    "layout(std430,binding=0)buffer Data{float D[];};void main(){D[0]=1.;}",
  )
  let opts : @shader_minifier.Options = Default::default()
  assert_eq(
    @shader_minifier.minify(source, options={
      ..opts,
      preserve_externals: true,
    }),
    source,
  )
  let hlsl = "cbuffer Params:register(b0){float4 color;};float4 main():SV_Target{return color;}"
  let buffer = @shader_minifier.minify_with_map(hlsl, options={
    ..opts,
    hlsl: true,
  })
  assert_true(buffer.externals.contains("color"))
  assert_eq(
    @shader_minifier.minify(hlsl, options={
      ..opts,
      hlsl: true,
      preserve_externals: true,
    }),
    hlsl,
  )
}

///|
test "GLSL interface block instances are rejected like upstream" {
  let source = "layout(std140)uniform Params{vec4 color;}params[2];out vec4 result;void main(){result=params[0].color;}"
  let defaults : @shader_minifier.Options = Default::default()
  for
    options in [
      defaults,
      { ..defaults, no_renaming: true, },
      { ..defaults, preserve_externals: true, },
    ] {
    try @shader_minifier.minify(source, options~) catch {
      @shader_minifier.ParseError(message) =>
        assert_eq(message, "Interface block instance names are not supported")
    } noraise {
      _ => fail("expected ParseError")
    }
  }
}

///|
test "small nonzero operands survive until constant folding" {
  let defaults : @shader_minifier.Options = Default::default()
  assert_eq(
    @shader_minifier.minify(
      "out vec4 color;void main(){color=vec4(1e-19*1e19,-1e-19*1e19,(1e-19+1e-19)*1e19,1e-19);}",
      options={ ..defaults, no_renaming: true, },
    ),
    "out vec4 color;void main(){color=vec4(1,-1,2,0.);}",
  )
}

///|
test "directive comments and continuations leave quoted delimiters intact" {
  assert_eq(
    @shader_minifier.minify(
      "#define BLOCK /* comment */ 2\n#define URL \"https://example.org/\" // end\n#define SUM 1+\\\r\n 2\nvoid main(){}",
    ),
    "#define BLOCK 2\n#define URL \"https://example.org/\"\n#define SUM 1+2\nvoid main(){}",
  )
}

///|
test "HLSL template declarations and structure methods use distinct names" {
  let defaults : @shader_minifier.Options = Default::default()
  let options = { ..defaults, hlsl: true, }
  assert_eq(
    @shader_minifier.minify(
      "template<typename T>struct Wrap{T value;};",
      options~,
    ),
    "template<typename T>struct T{T T;};",
  )
  assert_eq(
    @shader_minifier.minify(
      "struct Foo{float get(){return 1.;}float number;};",
      options~,
    ),
    "struct g{float get(){return 1.;};float g;};",
  )
  assert_eq(
    @shader_minifier.minify(
      "template<typename T>struct A{};template<>struct A<float>{};",
      options~,
    ),
    "template<typename T>struct T{};template<>struct e<float>{};",
  )
}

///|
test "only GLSL constructors count as pure built-in casts" {
  let defaults : @shader_minifier.Options = Default::default()
  let source = "void main(){float3 v=float3(1.,1.,1.);result=v.x;}"
  assert_eq(
    @shader_minifier.minify(source, options={
      ..defaults,
      hlsl: true,
      no_renaming: true,
    }),
    source,
  )
  assert_eq(
    @shader_minifier.minify("void main(){mat2x3 a=mat2x3(0.);use(a);}"),
    "void main(){use(mat2x3(0.));}",
  )
}

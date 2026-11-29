///|
test "a channel applies its Kraus matrices to a density matrix" {
  let excited = @maths.Matrix::from_array(2, 2, [
    @maths.Complex::zero(),
    @maths.Complex::zero(),
    @maths.Complex::zero(),
    @maths.Complex::one(),
  ])
  let damping = @qinfo.Channel::amplitude_damp(0.25)
  let result = damping.apply(excited)
  assert_true((result.at(0, 0).re - 0.25).abs() < 1.0e-12)
  assert_true((result.at(1, 1).re - 0.75).abs() < 1.0e-12)
  assert_eq(result.at(0, 1), @maths.Complex::zero())
  let wrong_size = Ok(damping.apply(@maths.Matrix::identity(4))) catch {
    error => Err(error)
  }
  assert_true(
    wrong_size is Err(@qinfo.ChannelError::InputShapeMismatch(2, 4, 4)),
  )
}

///|
test "matrix channel constructors validate completeness and mixture probabilities" {
  let identity = @maths.Matrix::identity(2)
  let zero = @maths.Matrix::generate(2, 2, (_, _) => @maths.Complex::zero())
  let incomplete = Ok(@qinfo.Channel::kraus([zero])) catch {
    error => Err(error)
  }
  assert_true(
    incomplete is Err(@qinfo.ChannelError::IncompleteKraus(0, 0, 1.0)),
  )
  let nonunitary = Ok(@qinfo.Channel::mixture([(1.0, zero)])) catch {
    error => Err(error)
  }
  assert_true(nonunitary is Err(@qinfo.ChannelError::IncompleteKraus(_, _, _)))
  let probabilities = Ok(@qinfo.Channel::mixture([(0.5, identity)])) catch {
    error => Err(error)
  }
  assert_true(probabilities is Err(@qinfo.ChannelError::ProbabilitySum(0.5)))
  let tolerance = Ok(@qinfo.Channel::kraus([identity], tolerance=0.0 / 0.0)) catch {
    error => Err(error)
  }
  assert_true(tolerance is Err(@qinfo.ChannelError::InvalidTolerance(_)))
}

///|
test "channel shapes distinguish a qudit reset from a two-qubit matrix" {
  let reset = @qinfo.Channel::reset(4U)
  let identity = @maths.Matrix::identity(4)
  let kraus = @qinfo.Channel::kraus([identity])
  let mixture = @qinfo.Channel::mixture([(1.0, identity)])
  assert_eq(reset.size(), 4)
  assert_eq(reset.arity(), 1)
  assert_eq(reset.shape().to_array(), [4U])
  for channel in [kraus, mixture] {
    assert_eq(channel.size(), 4)
    assert_eq(channel.arity(), 2)
    assert_eq(channel.shape().to_array(), [2U, 2U])
  }
  assert_eq(reset.apply(identity).at(0, 0), @maths.Complex::from_real(4.0))
}
